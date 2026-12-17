require Rails.root.join("lib/learning_module_track_merge")

# Finds all duplicated users and deletes them. This also doubles as a quick test
# for destroying user records.

# Raised when a pair of accounts cannot be merged without losing data (a row of the duplicate
# differs from the primary's row for the same key). It stops that pair only: the run reports
# the pair and goes on with the others. Neither row is ever deleted.
class UserMergeRefused < StandardError
  attr_reader :primary_id, :duplicate_id, :table, :row_ids, :note

  # `reason`: why the rows block the merge (by default: they differ from the primary's row for the same key);
  # `note`: the same, in a few words for the summary.
  def initialize(primary_id:, duplicate_id:, table:, row_ids:, reason: "differ from the primary's row for the same key", note: 'differ')
    @primary_id = primary_id
    @duplicate_id = duplicate_id
    @table = table
    @row_ids = row_ids
    @note = note
    super(
      "Cannot merge user #{duplicate_id} into #{primary_id}: #{table} rows #{row_ids.join(', ')} of the " \
      "duplicate #{reason}. Settle them by hand and run the task again."
    )
  end
end

namespace :users do
  desc 'Find and merge all duplicated user records. Uses the record with the
  most amount of associations to assume which record is the most-frequently
  used'

  task :merge_duplicates, [] => :environment do
    duplicated_emails = email_tally.keys

    puts "#{duplicated_emails.count} duplicated emails found."

    merged_users = []
    merged_pairs = []
    skipped_pairs = []
    duplicated_emails.each do |email|
      username = merge_duplicated_email(email, merged_pairs, skipped_pairs)
      merged_users << { username: username, email: email } if username
    end
    print_merge_summary(merged_pairs, skipped_pairs)

    # Writes this to root by default
    File.write('merged_emails_list.json', merged_users.to_json)
    puts "Wrote merged_emails_list.json to #{Dir.pwd}"

    duplicated_usernames = username_tally.keys
    puts "After email merge, there are #{duplicated_usernames.count} usernames duplicated."

    # The accounts of a skipped pair are left as they are, for whoever settles the pair; any other account that
    # shares a username with them is renamed as usual.
    skipped_ids = skipped_account_ids(skipped_pairs)
    renamed_users = []
    duplicated_usernames.each do |username|
      renamed = rename_duplicated_username(username, skipped_ids)
      renamed_users << renamed if renamed
    end

    File.write('renamed_username_list.json', renamed_users.to_json)
    puts "renamed_username_list.json written to #{Dir.pwd}"

    # What is still shared now is shared by accounts of skipped pairs only.
    still_duplicated = username_tally.keys
    if still_duplicated.any?
      puts "Usernames left duplicated because their pair was skipped: #{still_duplicated.join(', ')}"
    end
  end

  task :notify_modified_users, [] => :environment do
    # I just like json, could've been csv
    renamed_users = JSON.parse(File.read('renamed_username_list.json'))
    renamed_users
      # .take(4)
      .each do |user|
        TaskMailer
          .with(
            email: user['email'],
            previous_username: user['previous_username'],
            new_username: user['new_username']
          )
          .renamed_user
          .deliver_later
      end
    puts 'Sent out emails for renamed usernames'

    merged_emails = JSON.parse(File.read('merged_emails_list.json'))
    merged_emails
      # .take(4)
      .each do |user|
        TaskMailer
          .with(email: user['email'], username: user['username'])
          .merged_user
          .deliver_later
      end
  end

  desc 'Count users duplicated by email'
  task :count_duplicated_emails, [] => :environment do
    duplicated_emails = email_tally.keys

    User
      .unscope(where: :deleted)
      .where('lower(email) in (?)', duplicated_emails)
      .pluck(:username, :email, :created_at)
      .sort_by(&:last)
      .each do |username, email, created_at|
        puts "#{username}, #{email}, #{created_at.to_fs(:long)}"
      end

    puts "There are #{duplicated_emails.count} duplicated emails in total"
  end

  task :count_duplicated_usernames, [] => :environment do
    duplicated = username_tally.keys
    duplicated.each do |username|
      User
        .unscope(where: :deleted)
        .where('lower(username) = lower(?)', username)
        .pluck(:username, :email, :created_at)
        .sort_by(&:last)
        .each do |username, email, created_at|
          puts "#{username}, #{email}, #{created_at.to_fs(:long)}"
        end
    end

    puts "There are #{duplicated.count} duplicated usernames in total"
  end

  private

  def email_tally
    User
      .all
      .unscope(where: :deleted)
      .pluck(:email)
      .map(&:downcase)
      .sort
      .tally
      .filter { |k, v| v > 1 }
  end

  def username_tally
    User
      .all
      .unscope(where: :deleted)
      .pluck(:username)
      .map(&:downcase)
      .sort
      .tally
      .filter { |k, v| v > 1 }
  end

  # Renames the accounts that share the username, except those in `left_alone_ids`. Returns the changelog of the
  # last rename, or nil when every holder of the username is left alone.
  def rename_duplicated_username(username, left_alone_ids = [])
    users =
      User.unscope(where: :deleted).where('lower(username) = lower(?)', username)

    # Sanity check
    if users.count == 1
      raise "No duplicate records found for username #{username}. probably a deleted user?"
    end

    # Check if there's one and only one user deleted
    if users.where(deleted: false).count == 1
      # the rest are deleted users, change those instead
      users = users.where(deleted: true)
    end

    users = users.where.not(id: left_alone_ids)
    if users.none?
      puts "\tleft alone: #{username} (every holder is in a skipped pair)"
      return nil
    end

    changelog = {}

    suffixes = (111..999).to_a
    users
      .zip(suffixes.sample(users.count))
      .each do |user, suffix|
        user.username = user.username + suffix.to_s
        puts "#{user.username_was} => #{user.username}"
        changelog = {
          email: user.email,
          previous_username: user.username_was,
          new_username: user.username
        }
        user.save!
      end

    changelog
  end

  # The ids of the accounts in skipped pairs.
  def skipped_account_ids(skipped_pairs)
    skipped_pairs.flat_map { |pair| [pair[:primary_id], pair[:duplicate_id]] }.uniq
  end

  # One line per pair, then the totals. A skipped pair is listed with the table and rows to settle by hand. Every pair
  # also lists the duplicate's pending memberships closed before the merge, also when the merge was then refused.
  def print_merge_summary(merged_pairs, skipped_pairs)
    puts "Merged #{merged_pairs.count} pairs, skipped #{skipped_pairs.count} pairs."
    merged_pairs.each do |pair|
      puts "\tmerged: user #{pair[:duplicate_id]} into #{pair[:primary_id]}#{closed_checkouts_note(pair)}"
    end
    skipped_pairs.each do |pair|
      puts "\tskipped: user #{pair[:duplicate_id]} into #{pair[:primary_id]} " \
           "(#{pair[:table]} rows #{pair[:row_ids].join(', ')} #{pair.fetch(:note, 'differ')})#{closed_checkouts_note(pair)}"
    end
  end

  def closed_checkouts_note(pair)
    closed = pair.fetch(:closed_membership_ids, [])
    closed.empty? ? '' : "; pending memberships closed (restorable): #{closed.join(', ')}"
  end

  # Merges every duplicate of the email into one user. A pair that is refused is rolled back
  # on its own, recorded in skipped_pairs, and the rest go on. Returns the kept username, or
  # nil when no duplicate of this email could be merged.
  def merge_duplicated_email(email, merged_pairs = [], skipped_pairs = [])
    users =
      User
        .where('lower(email) = lower(?)', email)
        .unscope(where: :deleted)
        .sort_by { |u| count_associations(u) }
    if users.count == 1
      raise "Duplicated records were not found again for email #{email}. Probably a deleted user exists?"
    end
    puts "#{email} had #{users.count} records"
    merge_users_into_one(users, merged_pairs, skipped_pairs)
  end

  # users are sorted by number of associations, the last has the most.
  def merge_users_into_one(users, merged_pairs, skipped_pairs)
    # Prefer staff roles
    primary = users.find(&:staff?) || users.last # or most associations
    duplicates = users.excluding(primary)

    merged_any = false
    duplicates.each do |duplicate|
      closed = []
      begin
        close_pending_conflicts(primary, duplicate, closed)
        ActiveRecord::Base.transaction { merge_record(primary, duplicate) }
        duplicate.disconnect_cable!
        merged_pairs << { primary_id: primary.id, duplicate_id: duplicate.id, closed_membership_ids: closed }
        merged_any = true
      rescue UserMergeRefused => e
        puts "\tSkipped: #{e.message}"
        skipped_pairs << { primary_id: e.primary_id, duplicate_id: e.duplicate_id, table: e.table, row_ids: e.row_ids,
                           note: e.note, closed_membership_ids: closed }
      end
    end

    # Return the username left at the end
    merged_any ? primary.username : nil
  end

  # Both accounts with a pending membership (an open checkout) for the same tier: the primary's row checkout serves is
  # kept and the duplicate's is closed like a duplicate checkout (Membership#close_as_duplicate_of: its Shopify draft
  # deleted, the row marked failed and recorded in membership_duplicate_closures, so
  # memberships:restore_duplicate_closures can put it back). Runs before the merge transaction, as Shopify is called.
  # A row that cannot be closed (its draft is paid, Shopify keeps it payable or does not answer, or it changed) refuses
  # the merge of the pair; rows closed before it stay closed and are added to `closed`. A primary row that vanished
  # meanwhile leaves nothing to close against: the row is reported and left pending.
  def close_pending_conflicts(primary, duplicate, closed = [])
    Membership.pending_conflicts(primary, duplicate).each do |row|
      outcome = close_pending_conflict(primary, duplicate, row)
      puts "\tPending membership #{row.id} of the duplicate, closed in favour of the kept user's: #{outcome}"
      closed << row.id if outcome == :closed
      next if %i[closed vanished].include?(outcome)

      raise UserMergeRefused.new(primary_id: primary.id, duplicate_id: duplicate.id, table: 'memberships', row_ids: [row.id],
                                 **pending_conflict_refusal(row, outcome))
    end
  end

  def close_pending_conflict(primary, duplicate, row)
    kept = Membership.served_pending(primary.id, row.membership_tier_id)
    return :vanished unless kept

    row.close_as_duplicate_of(kept, allowed_user_ids: [primary.id, duplicate.id])
  rescue *Payments::ShopifyAdapter::DraftOrders::FAILURES => e
    raise UserMergeRefused.new(primary_id: primary.id, duplicate_id: duplicate.id, table: 'memberships', row_ids: [row.id],
                               reason: "is a pending checkout whose draft could not be closed: Shopify failed (#{e.class})",
                               note: "is a pending checkout, Shopify failed (#{e.class})")
  end

  def pending_conflict_refusal(row, outcome)
    if outcome == :paid
      return { reason: "is a pending checkout whose Shopify draft #{row.shopify_draft_order_id} is paid; apply its order first",
               note: 'is a pending checkout with a paid draft' }
    end

    { reason: "is a pending checkout for a tier the primary also has pending and could not be closed (#{outcome})",
      note: "is a pending checkout that could not be closed (#{outcome})" }
  end

  # Takes both users' row locks (the lock checkout takes, Membership.claim_pending) for the rest of the merge
  # transaction, in id order, so no checkout of either account can add a pending membership until the rows have moved.
  # A checkout that started after close_pending_conflicts, before these locks, leaves a new conflicting pair: the
  # merge of the pair is refused, changing nothing, and running the task again closes it.
  def lock_out_checkouts(primary, duplicate)
    [primary, duplicate].sort_by(&:id).each(&:lock!)
    conflicts = Membership.pending_conflicts(primary, duplicate).ids
    return if conflicts.empty?

    raise UserMergeRefused.new(primary_id: primary.id, duplicate_id: duplicate.id, table: 'memberships', row_ids: conflicts,
                               reason: 'is a pending checkout started during the merge, for a tier the primary also has pending',
                               note: 'is a pending checkout started during the merge')
  end

  # The duplicate's closed checkouts move to the primary unchanged (update_all keeps updated_at), so their closure
  # records still match them and they can be restored.
  def move_closed_checkouts(primary, duplicate)
    Membership.where(user_id: duplicate.id, id: Membership::DuplicateClosure.unrestored.select(:membership_id))
              .update_all(user_id: primary.id)
  end

  def merge_record(primary, duplicate)
    # https://api.rubyonrails.org/classes/ActiveRecord/Reflection/ClassMethods.html#method-i-reflect_on_all_associations
    # Reflect on all table-level associations
    # User.reflect_on_all_associations.map(&:macro).uniq
    lock_out_checkouts(primary, duplicate)
    merge_shared_tracks(primary, duplicate)
    move_closed_checkouts(primary, duplicate)
    discard_rows_primary_already_has(primary, duplicate)
    # We're going to hit all possible assocs, need to make sure there's a record to update
    User.reflect_on_all_associations.each do |assoc|
      case assoc.macro
      when :has_many
        merge_has_many_association(primary, duplicate, assoc)
      when :has_one
        merge_has_one_association(primary, duplicate, assoc)
      when :has_and_belongs_to_many
        merge_habtm_association(primary, duplicate, assoc)
      when :belongs_to
        # No action
        next
      else
        raise "Unexpected assocation macro #{assoc.macro}"
      end
    end

    repoint_remaining_user_references(primary, duplicate)
    duplicate.destroy!
  end

  # Tracks of a module both users have are merged into the primary's track by the same
  # rule the unique-index migration uses (best status, newest SCORM state, earliest
  # created_at, latest updated_at), so nothing the duplicate recorded is lost. The
  # primary's row is the one kept; tracks only the duplicate has are moved afterwards.
  def merge_shared_tracks(primary, duplicate)
    connection = ActiveRecord::Base.connection
    LearningModuleTrackMerge.merge!(
      connection,
      source: 'users:merge_duplicates',
      group: %w[learning_module_id],
      where: ActiveRecord::Base.sanitize_sql_array(['user_id IN (?)', [primary.id, duplicate.id]]),
      keeper_order: ActiveRecord::Base.sanitize_sql_array(['(user_id = ?) DESC, created_at, id', primary.id])
    )
  end

  # Foreign keys to users that the database would not keep: no action or restrict (it refuses the delete) and
  # nullify (it would erase the recorded user, for example who ended a volunteer task join).
  def user_reference_columns
    connection = ActiveRecord::Base.connection
    connection.tables.flat_map do |table|
      connection.foreign_keys(table).filter_map do |foreign_key|
        next unless foreign_key.to_table == 'users' && [nil, :restrict, :nullify].include?(foreign_key.on_delete)

        [table, foreign_key.column]
      end
    end
  end

  # Where a unique index would stop the duplicate's row from moving to the primary because
  # the primary already has a row with the same other columns, the duplicate's row is
  # dropped only when it holds exactly the same data as the primary's (every column but
  # id, the user and updated_at; created_at counts, as the signing date of a sheet). A row
  # that differs is never dropped: the merge of this pair is refused (UserMergeRefused) and only that pair is skipped, to be settled by hand. An index on the user
  # column alone cannot be settled by dropping anything, so it is left to fail loudly when
  # the row is moved.
  def discard_rows_primary_already_has(primary, duplicate)
    connection = ActiveRecord::Base.connection
    user_reference_columns.each do |table, column|
      connection.indexes(table).each do |index|
        others = merge_key_columns(index, column)
        next if others.empty?

        same_key = others.map do |other|
          "d.#{connection.quote_column_name(other)} = p.#{connection.quote_column_name(other)}"
        end
        delete_repeat_rows(connection, table, column, same_key + [same_data_condition(connection, table, column)],
                           primary, duplicate)
        raise_on_differing_rows(connection, table, column, same_key, primary, duplicate)
      end
    end
  end

  # The other columns of a whole-table unique index that includes the user column: the key a row of the
  # duplicate can share with a row of the primary. None for any other index, or one on the user column alone.
  def merge_key_columns(index, column)
    return [] unless index.unique && index.where.nil? && index.columns.is_a?(Array) && index.columns.include?(column)

    index.columns - [column]
  end

  def same_data_condition(connection, table, column)
    ignored = [connection.primary_key(table), column, 'updated_at'].compact.map { |name| connection.quote(name) }
    "(to_jsonb(d) - ARRAY[#{ignored.join(', ')}]) = (to_jsonb(p) - ARRAY[#{ignored.join(', ')}])"
  end

  def raise_on_differing_rows(connection, table, column, same_key, primary, duplicate)
    quoted_table = connection.quote_table_name(table)
    quoted_column = connection.quote_column_name(column)
    differing = connection.select_values(
      ActiveRecord::Base.sanitize_sql_array(
        ["SELECT d.#{connection.quote_column_name(connection.primary_key(table) || column)} FROM #{quoted_table} d " \
           "JOIN #{quoted_table} p ON #{same_key.join(' AND ')} AND p.#{quoted_column} = ? WHERE d.#{quoted_column} = ?",
         primary.id, duplicate.id]
      )
    )
    return if differing.empty?

    raise UserMergeRefused.new(primary_id: primary.id, duplicate_id: duplicate.id, table: table, row_ids: differing)
  end

  # Columns that reference users without a User association (supervisor_id, admin_id) and
  # the join tables without a primary key (training_sessions_users, ...) are repointed to
  # the primary; the foreign key would otherwise refuse to delete the duplicate. A join row
  # the primary already has, column for column, is dropped instead of moved twice: it is
  # the same row, not lost data.
  def repoint_remaining_user_references(primary, duplicate)
    connection = ActiveRecord::Base.connection
    user_reference_columns.each do |table, column|
      if connection.primary_key(table).nil?
        same = (connection.columns(table).map(&:name) - [column]).map do |other|
          quoted = connection.quote_column_name(other)
          "d.#{quoted} IS NOT DISTINCT FROM p.#{quoted}"
        end
        delete_repeat_rows(connection, table, column, same, primary, duplicate)
      end

      connection.update(
        ActiveRecord::Base.sanitize_sql_array(
          [
            "UPDATE #{connection.quote_table_name(table)} SET #{connection.quote_column_name(column)} = ? " \
              "WHERE #{connection.quote_column_name(column)} = ?",
            primary.id,
            duplicate.id
          ]
        )
      )
    end
  end

  def delete_repeat_rows(connection, table, column, same_conditions, primary, duplicate)
    quoted_table = connection.quote_table_name(table)
    quoted_column = connection.quote_column_name(column)
    conditions = ["d.#{quoted_column} = ?", "p.#{quoted_column} = ?"]
    connection.delete(
      ActiveRecord::Base.sanitize_sql_array(
        ["DELETE FROM #{quoted_table} d USING #{quoted_table} p WHERE #{(conditions + same_conditions).join(' AND ')}",
         duplicate.id, primary.id]
      )
    )
  end

  def merge_has_many_association(primary, duplicated, assoc)
    # The association can sometimes actually be a ThroughReflection, so there is
    # a join table we need to find
    if assoc.options[:through]
      merge_through_association(primary, duplicated, assoc)
    else
      assoc
        .klass # Get model class and run a query to find duplicate
        .where(assoc.foreign_key => duplicated.id)
        .find_each do |foreign_record|
          if assoc.klass == UserBookingApproval &&
               foreign_record.identity.blank?
            foreign_record.identity = 'Other'
          end
          # update in a map to get validations to run
          foreign_record.update!(assoc.foreign_key => primary.id)
          puts "\tUpdating has_many association #{assoc.name}"
        end
    end
  end

  def merge_through_association(primary, duplicated, assoc)
    # Find through join table
    through_assoc = User.reflect_on_association(assoc.options[:through])
    raise 'Join table not found' unless through_assoc

    through_assoc
      .klass
      .where(through_assoc.foreign_key => duplicated.id)
      .find_each do |foreign_record|
        # Check if the join record itself could be discarded too. Rather unlikely
        # but I want to find out
        record_attrs =
          foreign_record.attributes.except(
            'id',
            through_assoc.foreign_key,
            'created_at',
            'updated_at'
          )
        other_records =
          through_assoc
            .klass
            .where(through_assoc.foreign_key => primary.id)
            .where(record_attrs)

        if other_records.exists?
          puts "\tRecord already has through association #{assoc.name}, discarding..."
          # No need to move this over, delete
          foreign_record.destroy
        else
          puts "\tUpdating has_many through assocation #{assoc.name}"
          # Move over this record to point to primary
          foreign_record.update!(through_assoc.foreign_key => primary.id)
        end
      end
  end

  # move an association assoc from record duplicate to primary
  # This is a bit more tricky, as we can't just append to an array
  # Legacy users may hold several cards. Every card of the duplicate is unlinked through
  # the unlink rule (no actor here, so each card's mac_address stays as it is) and the rows
  # are kept; if the kept user holds no card, the duplicate's most recently used one is
  # linked to them through the link rule.
  def merge_cards(primary, duplicate)
    newest = Rfid.where(user_id: duplicate.id).order(:updated_at, :id).last
    Rfid.unlink_from_user!(duplicate, actor: nil)
    return unless newest && !Rfid.where(user_id: primary.id).exists?

    error = Rfid.link_to_user!(newest.card_number, primary)
    raise "card #{newest.card_number} could not move to the kept user: #{error}" if error
  end

  def merge_has_one_association(primary, duplicate, assoc)
    # Call a method named 'assoc'
    # NOTE : This works because there's no polymorphic associations. You should
    # never use them anyways
    foreign_record = duplicate.send(assoc.name)
    return unless foreign_record
    if assoc.klass == Rfid
      merge_cards(primary, duplicate)
    else
      foreign_record.update!(assoc.foreign_key => primary.id)
    end
    # the duplicate is destroyed next: its cached association must not show the old card
    duplicate.association(assoc.name).reset
  end

  def merge_habtm_association(primary, duplicate, assoc)
    # for a HABTM association the join table is only two ids, we have to run on
    # model for validations. Here we can also assume plurality of the accessor method
    duplicate
      .send(assoc.plural_name)
      .each do |foreign_record|
        # Remove duplicate
        foreign_record.users.delete(duplicate.id)
        # Add primary unless already present
        unless foreign_record.users.include? primary
          foreign_record.users << primary
        end
      end
  end

  # How many rows refer to the user through its associations (the run keeps the user with the most). A row the
  # user only belongs to (belongs_to) does not count.
  def count_associations(user)
    User.reflect_on_all_associations.sum { |assoc| association_row_count(user, assoc) }
  end

  def association_row_count(user, assoc)
    case assoc.macro
    when :has_many, :has_one
      assoc.options[:through] ? through_row_count(user, assoc) : direct_row_count(user, assoc)
    when :has_and_belongs_to_many
      join_row_count(user, assoc)
    else
      0
    end
  end

  # The rows of the association the through association goes through.
  def through_row_count(user, assoc)
    through_assoc = User.reflect_on_association(assoc.options[:through])
    return 0 unless through_assoc

    through_assoc.klass.where(through_assoc.foreign_key => user.id).count
  end

  # The rows whose foreign key names the user, when the associated table has that column.
  def direct_row_count(user, assoc)
    fk = assoc.foreign_key.to_s
    return 0 unless assoc.klass.column_names.include?(fk)

    assoc.klass.where(fk => user.id).count
  end

  def join_row_count(user, assoc)
    ActiveRecord::Base
      .connection
      .select_value("SELECT COUNT(*) FROM #{assoc.join_table} WHERE #{assoc.foreign_key} = #{user.id}")
      .to_i
  end
end

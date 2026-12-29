# frozen_string_literal: true

require "rails_helper"

# Shift is retired but shifts_users rows must not be orphaned when a shift is
# destroyed. A user is never destroyed, and a space with shifts is not either.
RSpec.describe "legacy shifts_users cleanup" do
  def join_count(where)
    ActiveRecord::Base.connection.select_value("SELECT count(*) FROM shifts_users WHERE #{where}").to_i
  end

  def link(shift, user)
    ActiveRecord::Base.connection.execute("INSERT INTO shifts_users (shift_id, user_id) VALUES (#{shift.id}, #{user.id})")
  end

  it "removes join rows when a shift is destroyed" do
    shift = Shift.create!(start_datetime: 1.day.ago, end_datetime: 1.day.ago + 1.hour)
    link(shift, create(:user, :regular_user))
    expect { shift.destroy! }.to change { join_count("shift_id = #{shift.id}") }.from(1).to(0)
  end

  it "keeps join rows with a user, who is never destroyed" do
    user = create(:user, :regular_user)
    shift = Shift.create!(start_datetime: 1.day.ago, end_datetime: 1.day.ago + 1.hour)
    link(shift, user)
    expect { expect(user.destroy).to be(false) }.not_to change { join_count("user_id = #{user.id}") }.from(1)
  end

  it "keeps the shifts and their join rows when the space's deletion is refused" do
    space = create(:space)
    shift = Shift.create!(space_id: space.id, start_datetime: 1.day.ago, end_datetime: 1.day.ago + 1.hour)
    link(shift, create(:user, :regular_user))

    expect { expect(space.destroy).to be(false) }.not_to change { join_count("shift_id = #{shift.id}") }.from(1)
    expect(Shift.exists?(shift.id)).to be(true)
  end
end

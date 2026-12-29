# frozen_string_literal: true

module FormCrawl
  # What the forms need beyond the page crawl's world: records that make a page show one more form,
  # and the pages reached by a step or a tab.
  module World
    def self.build(ctx, user)
      world = PageCrawl::World.new(ctx)
      add_records(ctx, world.records)
      add_own_records(ctx, world.records, user)
      world
    end

    def self.add_records(ctx, records)
      add_page_records(ctx, records)
      add_queue_records(ctx, records)
    end

    # What fills out a project, a repository and the target user's pages.
    def self.add_page_records(ctx, records)
      required = ctx.create(:proficient_project, :with_files)
      ctx.create(:project_requirement, proficient_project: records[:proficient_project], required_project: required)
      ctx.create(:comment, repository: records[:repository], user: ctx.create(:user, :regular_user))
      ctx.create(:rfid, user: records[:target])
      ctx.create(:project_proposal, user: records[:target])
      ctx.create(:membership_tier)
    end

    # What waits for somebody to act on it.
    def self.add_queue_records(ctx, records)
      records[:project_proposal].update_columns(approved: nil)
      volunteer = ctx.create(:user, :regular_user)
      ctx.create(:volunteer_task_request, volunteer_task: records[:volunteer_task], user: volunteer)
      ctx.create(:volunteer_hour, user: ctx.create(:user, :regular_user))
      ctx.create(:locker_rental, state: :reviewing, rented_by: ctx.create(:user, :regular_user))
      ctx.create(:locker_rental, :await_payment, rented_by: records[:target])
      sign_somebody_in(ctx)
    end

    # The dashboard and the training form list who is in the space: without somebody, no row and no box.
    # One visitor per space: signing in leaves every other space.
    def self.sign_somebody_in(ctx)
      Space.order(:id).each { |space| LabSession.sign_in(ctx.create(:user, :regular_user), space) }
    end

    # The signed-in person's own records (the owner role is the world's target user).
    def self.add_own_records(ctx, records, user)
      user = records[:target] if user == :owner
      return unless user

      ctx.create(:quick_access_link, user: user)
      records[:own_draft] = ctx.create(:key_request, user: user, space: records[:space]) unless user == records[:target]
    end

    # [[page name, path, request options], ...]
    def self.pages(world)
      routed_pages(world) + stepped_pages(world.records)
    end

    def self.routed_pages(world)
      PageCrawl.routes.filter_map do |route|
        next if PageCrawl.skip_reason(route)

        path, = PageCrawl.fill(route, world)
        next unless path

        options = PageCrawl::RequestOptions.for(route, world)
        path += ".#{options.delete(:format)}" if options.key?(:format)
        [route.path_spec, path, options]
      end
    end

    def self.stepped_pages(records)
      task = "/job_orders/#{records[:job_order].id}/task/#{records[:job_task].id}/edit"
      pages = (2..4).map { |step| ["job task step #{step}", task, { params: { step: step } }] }
      [records[:key_request], records[:own_draft]].compact.each do |request|
        path = "/key_requests/#{request.id}/steps"
        pages += (1..5).map { |step| ["key request step #{step}", path, { params: { step: step } }] }
      end
      pages + tab_pages
    end

    def self.tab_pages
      %w[pending processed approved].map do |tab|
        ["volunteer task requests, #{tab}", "/volunteer_task_requests", { params: { tab: tab } }]
      end
    end
  end
end

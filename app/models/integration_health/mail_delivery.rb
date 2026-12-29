# frozen_string_literal: true

module IntegrationHealth
  # Mail delivery: the SMTP credentials are set, staging mail goes to its one inbox (StagingMailRedirect), and the
  # delivery jobs (ApplicationMailDeliveryJob) do not fail. The app keeps no delivery log: the last mail sent is the
  # newest finished delivery job, and finished jobs are cleared after SolidQueue.clear_finished_jobs_after (a day).
  #
  # Not configured: mail is delivered by SMTP and credentials.<env>.smtp.amazon_ses is blank.
  # Red: in staging, no redirect address is set, so staging sends nothing.
  # Amber: a delivery job failed (a refused or undeliverable mail, listed in the jobs dashboard).
  class MailDelivery
    include Check

    REASONS = %i[smtp_missing staging_held failed_mail staging_redirected sending].freeze
    DELIVERY_JOBS = %w[ApplicationMailDeliveryJob ActionMailer::MailDeliveryJob].freeze

    def initialize(delivery_method: ActionMailer::Base.delivery_method,
                   smtp: Rails.application.credentials.dig(Rails.env.to_sym, :smtp, :amazon_ses),
                   staging: Rails.env.staging?, redirect_address: StagingMailRedirect.address)
      @delivery_method = delivery_method
      @smtp = smtp
      @staging = staging
      @redirect_address = redirect_address
    end

    def i18n_key = :mail

    def status
      return IntegrationHealth.off(:smtp_missing) if smtp? && @smtp.blank?
      return IntegrationHealth.failing(:staging_held) if @staging && @redirect_address.blank?
      return IntegrationHealth.warning(:failed_mail) if failed.positive?

      return IntegrationHealth.ok(:staging_redirected) if @staging

      IntegrationHealth.ok(:sending)
    end

    def facts
      settings = { delivery_method: @delivery_method.to_s }
      settings[:smtp_credentials] = @smtp.present? if smtp?
      settings[:staging_redirect] = @redirect_address.present? if @staging
      settings.merge(last_sent: delivery_jobs.maximum(:finished_at), failed_mail: failed)
    end

    private

    def smtp? = @delivery_method == :smtp

    def delivery_jobs = SolidQueue::Job.where(class_name: DELIVERY_JOBS)

    def failed = @failed ||= SolidQueue::FailedExecution.where(job_id: delivery_jobs.select(:id)).count
  end
end

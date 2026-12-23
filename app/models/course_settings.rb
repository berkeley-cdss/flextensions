# == Schema Information
#
# Table name: course_settings
#
#  id                                 :bigint           not null, primary key
#  auto_approve_days                  :integer          default(0)
#  auto_approve_extended_request_days :integer          default(0)
#  cc_course_staff                    :boolean          default(FALSE), not null
#  denial_email_subject               :string
#  denial_email_template              :text
#  email_subject                      :string
#  email_template                     :text
#  enable_emails                      :boolean          default(FALSE)
#  enable_extensions                  :boolean          default(FALSE)
#  enable_gradescope                  :boolean          default(FALSE)
#  enable_min_hours_before_deadline   :boolean          default(TRUE), not null
#  enable_pensive                     :boolean          default(FALSE), not null
#  enable_slack_webhook_url           :boolean
#  extend_late_due_date               :boolean          default(TRUE), not null
#  gradescope_course_url              :string
#  max_auto_approve                   :integer          default(0)
#  min_hours_before_deadline          :integer          default(0), not null
#  pending_notification_email         :string
#  pending_notification_frequency     :string
#  pensive_course_url                 :string
#  reply_email                        :string
#  slack_webhook_url                  :string
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  course_id                          :bigint           not null
#
#  email_subject / email_template hold the *approval* email; the denial_*
#  columns hold the *denial* email. The approval columns keep their original
#  names because renaming a column in use is not a safe migration. All four
#  columns are NULL unless staff customized them (see normalizes below), so a
#  course that has not edited a template always sends the current default.
#
# Indexes
#
#  index_course_settings_on_course_id  (course_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (course_id => courses.id)
#
# rubocop:enable Layout/LineLength

class CourseSettings < ApplicationRecord
  # Default email text lives in config/locales/en.yml (course_settings.email_defaults)
  # alongside the rest of the copy for the Email Templates page.
  # Sent when a request is approved (by staff or automatically).
  DEFAULT_APPROVAL_EMAIL_SUBJECT = I18n.t('course_settings.email_defaults.approval.subject').freeze
  DEFAULT_APPROVAL_EMAIL_TEMPLATE = I18n.t('course_settings.email_defaults.approval.body').freeze
  # Sent when course staff deny a request. (A student who cancels their own
  # request is not emailed.)
  DEFAULT_DENIAL_EMAIL_SUBJECT = I18n.t('course_settings.email_defaults.denial.subject').freeze
  DEFAULT_DENIAL_EMAIL_TEMPLATE = I18n.t('course_settings.email_defaults.denial.body').freeze

  # Column names for each outcome's subject/body pair, keyed by the request
  # status the email is sent for.
  EMAIL_TEMPLATE_COLUMNS = {
    'approved' => { subject: :email_subject, body: :email_template,
                    default_subject: DEFAULT_APPROVAL_EMAIL_SUBJECT, default_body: DEFAULT_APPROVAL_EMAIL_TEMPLATE },
    'denied' => { subject: :denial_email_subject, body: :denial_email_template,
                  default_subject: DEFAULT_DENIAL_EMAIL_SUBJECT, default_body: DEFAULT_DENIAL_EMAIL_TEMPLATE }
  }.freeze

  # Each frequency needs a matching GoodJob cron entry in config/application.rb,
  # otherwise nothing ever enqueues the digest for courses that select it.
  VALID_NOTIFICATION_FREQUENCIES = %w[hourly daily weekly].freeze

  belongs_to :course
  validates :course_id, uniqueness: true

  # Empty <select> and blank <input> submissions become "" — coerce to nil so
  # `allow_nil` behaves as expected and unset rows compare equal.
  normalizes :pending_notification_frequency, :pending_notification_email, with: ->(v) { v.presence }

  # A template is only stored when it differs from the default, so a course
  # that has not customized it always sends the current default text. The
  # same rule resets a template that is saved blank, and CRLF line endings
  # submitted from the form's textarea are stored as LF (see customized_template).
  normalizes :email_subject,
             with: ->(v) { CourseSettings.customized_template(v, DEFAULT_APPROVAL_EMAIL_SUBJECT) }
  normalizes :email_template,
             with: ->(v) { CourseSettings.customized_template(v, DEFAULT_APPROVAL_EMAIL_TEMPLATE) }
  normalizes :denial_email_subject,
             with: ->(v) { CourseSettings.customized_template(v, DEFAULT_DENIAL_EMAIL_SUBJECT) }
  normalizes :denial_email_template,
             with: ->(v) { CourseSettings.customized_template(v, DEFAULT_DENIAL_EMAIL_TEMPLATE) }

  before_save :ensure_system_user_for_auto_approval
  # Clear a stored email when notifications are turned off, so re-enabling
  # doesn't silently reuse a stale address.
  before_save -> { self.pending_notification_email = nil if pending_notification_frequency.nil? }

  validate :gradescope_url_is_valid, if: :enable_gradescope?
  validate :pensive_url_is_valid, if: :enable_pensive?
  validate :cc_course_staff_requires_reply_email, if: :cc_course_staff?
  validates :pending_notification_frequency, inclusion: { in: VALID_NOTIFICATION_FREQUENCIES }, allow_nil: true
  validates :pending_notification_email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP },
                                         if: -> { pending_notification_frequency.present? }
  after_save :create_or_update_gradescope_link
  after_save :create_or_update_pensive_link

  scope :with_pending_notifications, ->(frequency) {
    where(pending_notification_frequency: frequency)
    .where.not(pending_notification_email: nil)
  }

  # Returns nil when the submitted value is blank or matches the default
  # (ignoring line-ending and surrounding-whitespace differences), otherwise
  # the value with CRLF line endings converted to LF.
  def self.customized_template(value, default)
    return nil if value.blank?

    normalized = value.gsub("\r\n", "\n")
    normalized.strip == default.strip ? nil : normalized
  end

  # The subject and body templates to send for a request that reached the
  # given status ('approved' or 'denied'), falling back to the defaults for
  # anything not customized.
  def email_templates_for(status)
    columns = EMAIL_TEMPLATE_COLUMNS.fetch(status.to_s) do
      raise ArgumentError, "No email template for request status #{status.inspect}"
    end

    {
      subject: self[columns[:subject]].presence || columns[:default_subject],
      body: self[columns[:body]].presence || columns[:default_body]
    }
  end

  # Address that copies of student notifications go to, or nil when staff
  # copies are turned off.
  def staff_cc_email
    reply_email.presence if cc_course_staff?
  end

  def automatic_approval_enabled?
    return false unless enable_extensions?

    auto_approve_days.positive? || auto_approve_extended_request_days.positive?
  end

  # True when this save just turned on the Slack webhook, so callers know to
  # send a confirmation ping.
  def slack_webhook_just_enabled?
    enable_slack_webhook_url && slack_webhook_url.present? && saved_change_to_slack_webhook_url?
  end

  def slack_enabled_message
    ":wave: Slack notifications have been enabled for *#{course.course_name}* " \
      "(#{course.course_code}). You will now receive updates here!"
  end

  def ensure_system_user_for_auto_approval
    # Create the system user if auto-approval is being enabled
    return unless enable_extensions && auto_approve_days.to_i.positive?

    SystemUserService.ensure_auto_approval_user_exists
  end

  VALID_GRADESCOPE_URL = %r{\Ahttps://(www\.)?gradescope\.com/courses/\d+/?\z}

  # TODO: if disabled should unsync Gradescope assignments
  def create_or_update_gradescope_link
    return unless enable_gradescope

    gradescope_course_id = extract_gradescope_course_id(gradescope_course_url)
    CourseToLms.find_or_initialize_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID).tap do |course_to_lms|
      course_to_lms.external_course_id = gradescope_course_id
      course_to_lms.save!
    end
  end

  # Any page inside the class works: only the class id is used.
  PENSIVE_CLASS_URL = %r{\Ahttps://(?:www\.)?pensive\.com/(?:[^\s?#]+/)?classes/(?<clazz_id>[\w-]+)(?:[/?#]\S*)?\z}

  def create_or_update_pensive_link
    return unless enable_pensive

    CourseToLms.find_or_initialize_by(course_id: course.id, lms_id: Lms.PENSIVE_LMS.id).tap do |course_to_lms|
      course_to_lms.external_course_id = pensive_course_url[PENSIVE_CLASS_URL, :clazz_id]
      course_to_lms.save!
    end
  end

  def pensive_url_is_valid
    return if pensive_course_url&.match?(PENSIVE_CLASS_URL)

    errors.add(:pensive_course_url, 'must be a page in your Pensive class, like https://pensive.com/teacher/classes/abc123')
  end

  def cc_course_staff_requires_reply_email
    return if reply_email.present?

    errors.add(:cc_course_staff, 'requires a Course Reply Email Address to send copies to')
  end

  def gradescope_url_is_valid
    return if gradescope_course_url&.match?(VALID_GRADESCOPE_URL)

    errors.add(:gradescope_course_url, 'must be a valid Gradescope course URL like https://gradescope.com/courses/123456')
  end

  def extract_gradescope_course_id(gradescope_course_url)
    match = gradescope_course_url&.match(%r{gradescope\.com/courses/(\d+)})
    match && match[1]
  end
end

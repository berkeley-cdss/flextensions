# Facade for Pensive (https://pensive.com, formerly Pensieve).
#
# Like Gradescope, Pensive is used through one bot account that each course adds
# to its Pensive class. Unlike the other LMSs, extensions are a whole number of
# days added to the student's original deadline rather than a date.
class PensiveFacade < LmsFacade
  class PensiveAPIError < LmsFacade::LmsAPIError; end

  MAX_EXTENSION_DAYS = 365

  # The bot account is configured only here, from two environment variables.
  # They belong together: a Pensive API key acts as the account that created it,
  # so changing the account means changing both.
  def self.bot_email = ENV['PENSIVE_EMAIL'].presence
  def self.api_key = ENV['PENSIVE_API_KEY'].presence

  # Whether this server can offer Pensive to courses at all.
  def self.configured? = bot_email.present? && api_key.present?

  # Pensive always uses the bot account. The argument is accepted for
  # compatibility with the other facades.
  def initialize(_token = nil)
  end

  def self.from_user(_user = nil)
    new
  end

  # Synced assignments store the URL Pensive gave us (see Assignment#external_url),
  # which varies by assignment type. This is the general form.
  def self.assignment_url(base_url, external_course_id, external_assignment_id)
    "#{base_url}/teacher/classes/#{external_course_id}/my-assignments/#{external_assignment_id}"
  end

  # @param  [String] course_id the Pensive class id.
  # @return [Array<Lmss::Pensive::Assignment>] every assignment in the class.
  def get_all_assignments(course_id)
    client.list_assignments(course_id).map { |data| Lmss::Pensive::Assignment.new(data) }
  end

  # Grants an extension that reaches at least new_due_date.
  #
  # @param  [String] course_id the Pensive class id.
  # @param  [String] student_email email of a student on the Pensive roster.
  # @param  [String] assignment_id the Pensive assignment id.
  # @param  [String] new_due_date the approved due date.
  # @param  [String] _new_late_due_date ignored: Pensive always moves the late
  #   deadline by the same number of days as the due date.
  # @return [Lmss::Pensive::Override]
  # @raise  if Pensive did not confirm the extension.
  def provision_extension(course_id, student_email, assignment_id, new_due_date, _new_late_due_date = nil)
    assignment = synced_assignment(course_id, assignment_id)
    num_days = self.class.days_to_reach(assignment.due_date, Time.zone.parse(new_due_date))
    unless num_days.between?(1, MAX_EXTENSION_DAYS)
      raise PensiveAPIError, "Pensive extensions must be between 1 and #{MAX_EXTENSION_DAYS} days (this one is #{num_days})"
    end

    client.grant_extension(assignment_url: assignment.external_url, student_email: student_email, num_days: num_days)
    Lmss::Pensive::Override.new(student_email: student_email, num_days: num_days)
  end

  # The fewest whole days that move original to target or later. Pensive keeps the
  # original time of day, so a target later in the day rounds up: a student is
  # never given less time than was approved. Counts calendar days rather than
  # 24-hour periods so daylight saving changes do not add a day.
  def self.days_to_reach(original, target)
    original = original.in_time_zone
    target = target.in_time_zone
    days = (target.to_date - original.to_date).to_i
    original + days.days < target ? days + 1 : days
  end

  private

  def client
    @client ||= Lmss::Pensive::Client.new(self.class.api_key)
  end

  def synced_assignment(course_id, assignment_id)
    assignment = Assignment.joins(:course_to_lms)
                           .where(course_to_lmss: { lms_id: PENSIVE_LMS_ID, external_course_id: course_id })
                           .find_by(external_assignment_id: assignment_id)
    raise PensiveAPIError, 'This assignment has no due date from Pensive. Sync assignments and try again.' if assignment&.due_date.nil?

    assignment
  end
end

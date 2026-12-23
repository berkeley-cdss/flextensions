# Facade for Pensive (https://pensive.com, formerly Pensieve).
#
# Like Gradescope, Pensive is used through one bot account that each course adds
# to its Pensive class.
class PensiveFacade < LmsFacade
  class PensiveAPIError < LmsFacade::LmsAPIError; end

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

  def self.student_deadlines? = true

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

  # The deadline that applies to a student now: their extension's if they have
  # one, otherwise their section's or the assignment's.
  #
  # @return [Lmss::Pensive::Override] without an id if they have no extension.
  def student_deadline(assignment_url, student_email)
    Lmss::Pensive::Override.new(client.student_deadline(assignment_url: assignment_url, student_email: student_email))
  end

  # Sets the student's extension, replacing any they already have on the
  # assignment, including one set in Pensive.
  #
  # @param  [String] course_id the Pensive class id.
  # @param  [String] student_email email of a student on the Pensive roster.
  # @param  [String] assignment_id the Pensive assignment id.
  # @param  [String] new_due_date the approved due date, with a UTC offset.
  # @param  [String] new_late_due_date the late deadline, or nil to leave it to
  #   Pensive: the student's own, or the new due date if that is later.
  # @return [Lmss::Pensive::Override]
  # @raise  if Pensive did not confirm the extension.
  def provision_extension(course_id, student_email, assignment_id, new_due_date, new_late_due_date = nil)
    assignment = synced_assignment(course_id, assignment_id)
    student = client.set_extension(
      assignment_url: assignment.external_url,
      student_email: student_email,
      due_time: new_due_date,
      late_due_time: new_late_due_date
    )
    Lmss::Pensive::Override.new(student)
  end

  private

  def client
    @client ||= Lmss::Pensive::Client.new(self.class.api_key)
  end

  def synced_assignment(course_id, assignment_id)
    assignment = Assignment.joins(:course_to_lms)
                           .where(course_to_lmss: { lms_id: PENSIVE_LMS_ID, external_course_id: course_id })
                           .find_by(external_assignment_id: assignment_id)
    raise PensiveAPIError, 'This assignment was not found. Sync assignments and try again.' if assignment.nil?

    # After a course switches to another class, assignments from the old one
    # still have its URL, and the extension would go there.
    unless assignment.external_url[CourseSettings::PENSIVE_CLASS_URL, :clazz_id] == course_id
      raise PensiveAPIError, 'This assignment is from a different Pensive class than the one this course is linked to now. ' \
                             "Sync assignments, then use the linked class's assignment instead."
    end

    assignment
  end
end

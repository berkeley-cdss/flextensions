# The deadlines a student has on an assignment before any extension. They are the
# assignment's own unless the LMS gives the student different ones, such as their
# section's in Pensive.
StudentDeadline = Data.define(:due_date, :late_due_date) do
  def self.for(assignment, user)
    main = new(due_date: assignment.due_date, late_due_date: assignment.late_due_date)
    return main unless assignment.student_deadlines?

    from_lms(assignment, user) || from_last_request(assignment, user) || main
  end

  # Nil when the LMS cannot say. Once a student has an extension, it only reports
  # the extended deadline, which must not be used as the original: the days
  # already granted would stop counting toward the course's limits.
  def self.from_lms(assignment, user)
    current = assignment.lms_facade.from_user(nil).student_deadline(assignment.external_url, user.email)
    return if current.id.present? || current.override_due_date.blank?

    new(due_date: Time.zone.parse(current.override_due_date),
        late_due_date: current.override_late_due_date.presence && Time.zone.parse(current.override_late_due_date))
  rescue StandardError => e
    # e.g. Pensive is down, or the student is not on its roster. This must not
    # stop a student from submitting a request.
    Rails.logger.warn "Could not look up the student's deadline for assignment #{assignment.id}: #{e.message}"
    nil
  end
  private_class_method :from_lms

  # What was known when the student last made a request for this assignment.
  def self.from_last_request(assignment, user)
    request = Request.where(assignment: assignment, user: user).order(:id).last
    new(due_date: request.original_due_date, late_due_date: request.original_late_due_date) if request
  end
  private_class_method :from_last_request
end

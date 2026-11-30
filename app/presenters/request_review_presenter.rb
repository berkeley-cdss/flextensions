# Presents the extra context an instructor needs when reviewing an extension
# request before approving or denying it: the student's other requests in the
# same course (to spot patterns), summary counts, their enrollment, and the
# dates that would be applied on approval.
class RequestReviewPresenter
  def initialize(request)
    @request = request
    @course = request.course
  end

  def student_name
    @request.user.name
  end

  # The student's other extension requests in this course, newest first.
  def student_requests
    @student_requests ||= @course.requests
                                 .where(user_id: @request.user_id)
                                 .where.not(id: @request.id)
                                 .includes(:assignment)
                                 .order(created_at: :desc)
  end

  def request_counts
    @request_counts ||= student_requests.group_by(&:status).transform_values(&:count)
  end

  def approved_count
    request_counts['approved'].to_i
  end

  def pending_count
    request_counts['pending'].to_i
  end

  def denied_count
    request_counts['denied'].to_i
  end

  def enrollment
    return @enrollment if defined?(@enrollment)

    @enrollment = @course.enrollments.find_by(user_id: @request.user_id)
  end

  def allow_extended_requests?
    enrollment&.allow_extended_requests || false
  end

  # The late due date that would be set on the assignment if this request is
  # approved, or nil when it cannot be calculated or the request can't be approved.
  def new_late_due_date
    return nil unless @request.requested_due_date.present? && @request.assignment&.due_date.present?
    return nil unless @request.extends_current_deadline?

    @request.calculate_new_late_due_date
  end

  # Whether the request was submitted after the assignment's original due date.
  def submitted_after_deadline?
    due_date = @request.assignment&.due_date
    due_date.present? && @request.created_at > due_date
  end

  # The student's latest-ending approved extension for this same assignment,
  # not counting this request, or nil if they have none. Matches the "widest
  # approved extension" rule used by Request.total_approved_late_days_by_user.
  def current_extension
    return @current_extension if defined?(@current_extension)

    @current_extension = student_requests
                         .select { |r| r.status == 'approved' && r.assignment_id == @request.assignment_id }
                         .max_by(&:requested_due_date)
  end

  def extended?
    current_extension.present?
  end

  # The student's due date for this assignment, counting approved extensions.
  def current_due_date
    current_extension&.requested_due_date || @request.assignment&.due_date
  end

  # Whether the request was submitted after the student's current due date,
  # i.e. after their extended deadline when they already had an extension.
  def submitted_after_current_deadline?
    due_date = current_due_date
    due_date.present? && @request.created_at > due_date
  end

  # Whether the extension was actually provisioned in the LMS. Set when an
  # approval successfully creates the override, so staff can confirm the LMS
  # side succeeded rather than only trusting the "approved" status.
  def provisioned?
    @request.external_extension_id.present?
  end
end

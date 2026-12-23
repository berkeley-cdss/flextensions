module RequestsHelper
  def text_label_for(request)
    "Request for #{request.user.try(:name) || 'N/A'} - #{request.assignment&.name || 'N/A'}"
  end

  # Label for an assignment in a select. When another enabled assignment in the
  # course shares this name, the LMS name is appended so the two can be told apart.
  def assignment_option_label(assignment, duplicate_names)
    return assignment.name unless duplicate_names.include?(assignment.name)

    "#{assignment.name} [#{assignment.course_to_lms.lms.lms_name}]"
  end

  # How extension_form_controller.js expects original deadlines to be written.
  def form_deadline(time)
    time&.strftime('%a, %b %-d, %Y at %-I:%M%P')
  end

  # Builds the `options_for_select` entries for the assignment dropdowns,
  # carrying the original due dates as data attributes for the Stimulus
  # extension-form controller.
  def assignment_select_options(assignments, course, selected)
    duplicate_names = course.duplicate_assignment_names
    options = assignments.map do |assignment|
      [
        assignment_option_label(assignment, duplicate_names),
        assignment.id,
        {
          'data-original-due-date' => form_deadline(assignment.due_date),
          'data-original-late-due-date' => form_deadline(assignment.late_due_date),
          'data-student-deadline-url' => (student_deadline_course_requests_path(course, assignment_id: assignment.id) if assignment.student_deadlines?)
        }
      ]
    end
    options_for_select(options, selected)
  end

  # Badge that flags a request's unresolved failure (see
  # Request#unresolved_failure) in the requests table; hovering shows the
  # detail. requests_controller.js builds the same badge when an approval
  # fails without a page reload, so keep the two in step.
  def failure_badge(failure)
    return unless failure

    content_tag(:span, class: 'badge text-bg-warning', title: failure.message, data: { failure_badge: true }) do
      safe_join([ content_tag(:i, '', class: 'fas fa-triangle-exclamation', aria: { hidden: true }), ' ', failure.label ])
    end
  end

  def status_export_string(request)
    case request.status
    when 'pending'
      failure = request.unresolved_failure
      failure ? "Pending (#{failure.label}: #{failure.message})" : 'Pending'
    when 'approved'
      if request.auto_approved
        "Auto Approved on #{request.decided_at.strftime('%a, %b %-d at %-I:%M%P')} by Auto Approval System"
      else
        "Approved on #{request.decided_at.strftime('%a, %b %-d at %-I:%M%P')} by #{request.last_processed_by_user&.name || 'Unknown'}"
      end
    when 'denied'
      "Denied on #{request.decided_at.strftime('%a, %b %-d at %-I:%M%P')} by #{request.last_processed_by_user&.name || 'Unknown'}"
    else
      'Unknown'
    end
  end

  # The flash message after a mass approve/deny. stale_count is how many of the
  # failures were requests whose date the assignment's deadline has since passed;
  # nothing else on the page explains those, so the message does.
  def mass_action_message(action_label, processed_count:, failed_count:, stale_count: 0)
    processed = "#{pluralize(processed_count, 'request')} #{action_label}"
    return "#{processed} successfully." if failed_count.zero?

    message = "#{processed}. #{failed_count} failed."
    return message if stale_count.zero?

    "#{message} #{pluralize(stale_count, 'request')} can't be approved because the requested date " \
      'is not later than the current due date.'
  end

  # Staff guidance for a request whose date the assignment's due date has moved
  # past, or nil when no notice is needed.
  def deadline_moved_staff_message(request)
    return unless deadline_moved_notice?(request)

    if request.status == 'approved'
      "#{deadline_moved_intro} this extension no longer adds any time. #{lms_display_name(request)} may still be " \
        "using this earlier date for this student. Please check the student's date in #{lms_display_name(request)} " \
        "and remove the extension there if it isn't needed."
    else
      "#{deadline_moved_intro} this request can't be approved. Edit it to choose a later date, or deny it."
    end
  end

  # Student guidance for a request whose date the assignment's due date has
  # moved past, or nil when no notice is needed.
  def deadline_moved_student_message(request)
    return unless deadline_moved_notice?(request)

    if request.status == 'approved'
      "#{deadline_moved_intro} this extension no longer adds any time. #{lms_display_name(request)} may still be " \
        "using this earlier date for you. Please contact your course staff if it hasn't been updated."
    else
      "#{deadline_moved_intro} this request can't be approved. Edit it to choose a later date."
    end
  end

  private

  def deadline_moved_notice?(request)
    !request.extends_current_deadline? && request.status != 'denied'
  end

  def deadline_moved_intro
    "This date is no longer later than the assignment's current due date, so"
  end

  # The name of the LMS this request's assignment comes from, e.g. "Canvas".
  def lms_display_name(request)
    request.assignment&.course_to_lms&.lms&.lms_name.presence || 'Canvas or Gradescope'
  end
end

class GradescopeFacade < LmsFacade
  class GradescopeAPIError < StandardError; end

  GRADESCOPE_URL = ENV.fetch('GRADESCOPE_URL', 'https://www.gradescope.com')

  def initialize(_token = nil)
    @api_token = nil # Gradescope does not support API tokens.
    @gradescope_conn = nil  # Wait until authenticated
  end

  # The Gradescope API Client does not operate with user tokens.
  # Instead, it uses a service account.
  # We maintain this method for compatibility with other facade instances.
  def self.from_user(_user = nil)
    new
  end

  def self.assignment_url(base_url, external_course_id, external_assignment_id)
    "#{base_url}/courses/#{external_course_id}/assignments/#{external_assignment_id}"
  end

  ### Review the Canvas Facade for methods which might need to be implemented here.
  # Add those methods to the base facade as well.

  ##
  # Gets all Gradescope assignments for a course.
  #
  # @param  [String] course_id the Gradescope course id to fetch assignments for.
  # @return [Array<Lmss::Gradescope::Assignment>] list of assignments in the course.
  def get_all_assignments(course_id)
    ensure_authenticated!
    begin
      # Get HTML content from Gradescope
      html = @gradescope_conn.get("/courses/#{course_id}/assignments")
      if html.blank?
        Rails.logger.error 'Failed to fetch assignments: No response'
        return []
      end

      # Extract React props containing assignment data from HTML
      props = @gradescope_conn.extract_react_props(html, 'AssignmentsTable')
      return [] unless props

      assignment_data = props['table_data'] || []
      assignment_data.map { |data| Lmss::Gradescope::Assignment.new(data) }
    rescue Lmss::Gradescope::AuthenticationError => e
      Rails.logger.error "Authentication failed: #{e.message}"
      raise e
    rescue => e
      Rails.logger.error "Failed to fetch Gradescope assignments: #{e.message}"
      Rails.error.report(e, handled: true,
                         context: { component: 'gradescope', operation: 'get_all_assignments', course_id: course_id })
      []
    end
  end

  ##
  # Gets a list of the assignment overrides for a specified assignment.
  #
  # @param   [String]    courseId     the course to fetch the overrides from.
  # @param   [String]    assignmentId the assignment to fetch the overrides from.
  # @return  [Array<Lmss::Gradescope::Override>] all of the overrides for the specified assignment.
  def get_assignment_overrides(course_id, assignment_id)
    ensure_authenticated!
    begin
      html = @gradescope_conn.get("/courses/#{course_id}/assignments/#{assignment_id}/extensions")
      if html.blank?
        Rails.logger.error 'Failed to fetch assignment extensions: No response'
        return []
      end

      # Extract React props containing overrides data from HTML
      overrides_data = @gradescope_conn.extract_all_react_props(html, 'EditExtension')
      return [] unless overrides_data

      overrides_data.map { |data| Lmss::Gradescope::Override.new(data) }
    rescue => e
      Rails.logger.error "Failed to fetch assignment extensions: #{e.message}"
      Rails.error.report(e, handled: true,
                         context: { component: 'gradescope', operation: 'get_assignment_overrides', course_id: course_id, assignment_id: assignment_id })
      []
    end
  end

  def get_existing_student_override(course_id, assignment_id, student_id)
    ensure_authenticated!
    overrides = get_assignment_overrides(course_id, assignment_id)
    overrides.find { |override| override.student_id == student_id }
  end

  ##
  # Provisions a new extension to a user.
  #
  # @param   [String] courseId the course to provision the extension in.
  # @param   [String] email of student to provision the extension for.
  # @param   [String] assignmentId the assignment the extension should be provisioned for.
  # @param   [String] newDueDate the date the assignment should be due.
  # @param   [String] newLateDueDate the late due date (optional, nil means no late due date set).
  # @return  [Lmss::Gradescope::BaseExtension] the extension that was provisioned.
  # @raises  [GradescopeAPIError] if the extension could not be created or confirmed.
  #   Callers rely on this: a return value means Gradescope has the extension.
  def provision_extension(course_id, student_email, assignment_id, new_due_date, new_late_due_date = nil)
    ensure_authenticated!
    begin
      # get extension page
      html = @gradescope_conn.get("/courses/#{course_id}/assignments/#{assignment_id}/extensions")
      raise GradescopeAPIError, "Gradescope returned no response for the assignment's extensions page" if html.blank?

      # Extract React props containing students data from HTML
      students_data = @gradescope_conn.extract_react_props(html, 'AddExtension')
      raise GradescopeAPIError, "Could not read the student list from the assignment's extensions page on Gradescope" unless students_data

      student_data = students_data['students'].find { |s| s['email'] == student_email }
      raise GradescopeAPIError, "Student #{student_email} was not found in the Gradescope course" unless student_data

      student_id = student_data['id']

      # Build request payload
      request_payload = {
        'override' => {
          'user_id' => student_id,
          'settings' => {},
          'visible' => true
        }
      }

      if new_due_date
        request_payload['override']['settings']['due_date'] = {
          'type' => 'absolute',
          'value' => new_due_date
        }
        # Only set hard_due_date (late due date) if explicitly provided
        if new_late_due_date
          request_payload['override']['settings']['hard_due_date'] = {
            'type' => 'absolute',
            'value' => new_late_due_date
          }
        end
      end

      @gradescope_conn.post(
        "/courses/#{course_id}/assignments/#{assignment_id}/extensions", request_payload)

      # get id of created extension
      override = get_existing_student_override(course_id, assignment_id, student_id)
      raise GradescopeAPIError, "Gradescope did not show an extension for #{student_email} after it was submitted" unless override

      # The student may already have had an extension. Finding one is not
      # enough: it has to carry the dates that were just submitted.
      confirmed = new_due_date.nil? ||
                  (same_time?(override.override_due_date, new_due_date) &&
                   (new_late_due_date.nil? || same_time?(override.override_late_due_date, new_late_due_date)))
      unless confirmed
        raise GradescopeAPIError, "Gradescope still shows different dates for #{student_email}'s extension after it was submitted"
      end

      override
    rescue => e
      Rails.logger.error "Failed to provision extension: #{e.message}"
      raise e
    end
  end

  private

  # Whether two timestamps, as strings in any format Time can parse, are the
  # same moment. A missing or unreadable value never matches.
  def same_time?(actual, expected)
    return false if actual.blank? || expected.blank?

    Time.zone.parse(actual.to_s) == Time.zone.parse(expected.to_s)
  rescue ArgumentError
    false
  end

  # Performs authentication to Gradescope if not already authenticated.
  def ensure_authenticated!
    return if @gradescope_conn

    @gradescope_conn = Lmss::Gradescope::Client.new(
      ENV.fetch('GRADESCOPE_EMAIL'),
      ENV.fetch('GRADESCOPE_PASSWORD'),
    )
    raise GradescopeAPIError, 'Failed to authenticate to Gradescope' unless @gradescope_conn
  end
end

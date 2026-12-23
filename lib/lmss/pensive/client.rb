require 'faraday'

module Lmss
  module Pensive
    # JSON client for Pensive's external client API (v1).
    class Client
      BASE_URL = 'https://api.pensive.com/api/b2s/v1/external-client/'.freeze

      def initialize(api_key)
        raise AuthenticationError, 'The Pensive integration is not set up on this Flextensions server.' if api_key.blank?

        @conn = Faraday.new(url: BASE_URL, request: { open_timeout: 10, timeout: 30 }) do |f|
          f.request :json
          f.headers['Authorization'] = "Bearer #{api_key}"
          f.adapter Faraday.default_adapter
        end
      end

      # @param  [String] clazz_id the Pensive class id.
      # @return [Array<Hash>] every assignment in the class, released or not.
      def list_assignments(clazz_id)
        body = request { @conn.get('assignments', { clazz_id: clazz_id }) }
        assignments = body['assignments'] if body.is_a?(Hash)
        raise RequestError, 'Pensive returned an unexpected list of assignments.' unless assignments.is_a?(Array)

        assignments
      end

      # People wait on this while filling in a form, so it gives up quickly.
      #
      # @return [Hash] the student's current deadlines, and extension if any.
      def student_deadline(assignment_url:, student_email:)
        body = request do
          @conn.get('extensions', { assignment_url: assignment_url, student_email: student_email }) do |req|
            req.options.open_timeout = 3
            req.options.timeout = 5
          end
        end
        student = body['students']&.first if body.is_a?(Hash)
        raise RequestError, "Pensive did not return the student's deadline." unless student.is_a?(Hash)

        student
      end

      # Replaces any extension the student has on the assignment, so repeating a
      # request is safe. Without late_due_time, Pensive keeps the student's late
      # deadline, or moves it to due_time if that is later.
      #
      # @return [Hash] the student's deadlines and extension after the change.
      def set_extension(assignment_url:, student_email:, due_time:, late_due_time: nil)
        payload = { assignment_url: assignment_url, student_email: student_email,
                    due_time: due_time, late_due_time: late_due_time }.compact
        body = request { @conn.put('extensions', payload) }
        student = body['student'] if body.is_a?(Hash)
        raise RequestError, 'Pensive did not confirm the extension.' unless student.is_a?(Hash)

        student
      end

      private

      def request
        response = yield
        # 409: something changed while the request ran; Pensive says to resend.
        response = yield if response.status == 409
        handle_response(response)
      rescue Faraday::Error => e
        raise RequestError, "Could not reach Pensive: #{e.message}"
      end

      def handle_response(response)
        case response.status
        when 200..299
          parse(response)
        when 401
          raise AuthenticationError, "Pensive rejected the Flextensions API key. #{error_detail(response)}".strip
        when 403
          raise AuthenticationError,
                "Flextensions does not have access to this Pensive class. Please add #{PensiveFacade.bot_email} " \
                'as an instructor in Pensive, then try again.'
        when 429
          raise RequestError, 'Pensive is receiving too many requests. Please try again in a few minutes.'
        else
          raise RequestError, "Pensive returned an error (HTTP #{response.status}). #{error_detail(response)}".strip
        end
      end

      # Parsed here because Faraday's JSON response middleware fails with json 3.
      # Returns nil for a body that is not JSON, e.g. a proxy's error page.
      def parse(response)
        JSON.parse(response.body)
      rescue JSON::ParserError, TypeError
        nil
      end

      # `detail` is a sentence, or a list of invalid fields for a 422.
      def error_detail(response)
        body = parse(response)
        detail = body['detail'] if body.is_a?(Hash)
        detail = detail.filter_map { |field| field['msg'] if field.is_a?(Hash) }.to_sentence if detail.is_a?(Array)
        detail.to_s.truncate(300)
      end
    end
  end
end

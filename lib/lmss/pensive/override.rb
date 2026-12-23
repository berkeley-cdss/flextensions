module Lmss
  module Pensive
    # A student's deadlines on an assignment, as returned by /extensions.
    class Override < BaseOverride
      attr_reader :id, :student_id, :override_due_date, :override_late_due_date

      def initialize(data)
        @id = data.dig('extension', 'extension_id')
        @student_id = data['student_email']
        @override_due_date = data['due_time']
        @override_late_due_date = data['late_due_time']
      end

      # Pensive extensions do not change when an assignment is released.
      def override_release_date = nil
    end
  end
end

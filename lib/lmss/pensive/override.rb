module Lmss
  module Pensive
    # Pensive only confirms that an extension was granted: it returns no id or
    # dates, and extensions cannot be read back. This records what was sent.
    class Override < BaseOverride
      attr_reader :student_id, :num_days

      def initialize(student_email:, num_days:)
        @student_id = student_email
        @num_days = num_days
      end

      def id = nil
      def override_release_date = nil
      def override_due_date = nil
      def override_late_due_date = nil
    end
  end
end

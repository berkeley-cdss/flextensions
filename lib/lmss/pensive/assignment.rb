module Lmss
  module Pensive
    class Assignment < BaseAssignment
      attr_reader :id, :name, :release_date, :due_date, :late_due_date, :url

      # These are the assignment's own dates. A section can have different ones
      # (`section_timings`), which Flextensions does not track.
      def initialize(data)
        @id = data['assignment_id']
        @name = data['name']
        @release_date = data['release_time']
        @due_date = data['due_time']
        @late_due_date = data['late_due_time']
        @url = data['assignment_url']
      end
    end
  end
end

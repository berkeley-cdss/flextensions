module Lmss
  module Pensive
    # Messages are shown to course staff (sync errors and the request action
    # log), so they should say what to do next where possible.
    class Error < StandardError; end
  end
end

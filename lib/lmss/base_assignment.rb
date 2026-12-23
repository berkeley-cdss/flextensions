module Lmss
  class BaseAssignment
    def id = raise(NotImplementedError)
    def name = raise(NotImplementedError)
    def release_date = raise(NotImplementedError)
    def due_date = raise(NotImplementedError)
    def late_due_date = raise(NotImplementedError)
    # Only for LMSs whose assignment URLs cannot be built from ids.
    def url = nil
  end
end

module Lmss
  module Pensive
    # Pensive refused the bot account: its API key is missing or invalid, or it
    # is not an instructor of the class. Retrying cannot succeed.
    class AuthenticationError < Error; end
  end
end

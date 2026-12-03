# last_action_at is when a request was last approved or denied. Until now
# updated_at stood in for that, but updated_at also moves on unrelated writes.
#
# Requests decided before this column existed are filled in by a rake task,
# not here: run `bin/rails requests:backfill_last_action_at` after deploying.
class AddLastActionAtToRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :requests, :last_action_at, :datetime
  end
end

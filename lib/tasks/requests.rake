# frozen_string_literal: true

namespace :requests do
  desc 'Set last_action_at from updated_at on requests decided before the column existed'
  task backfill_last_action_at: :environment do
    # updated_at is the best record we have of when these requests were decided.
    # Requests that already have last_action_at are left alone, so this is safe
    # to run more than once.
    updated = Request.where.not(status: 'pending').where(last_action_at: nil)
                     .update_all('last_action_at = updated_at') # rubocop:disable Rails/SkipsModelValidations

    puts "Backfilled last_action_at on #{updated} #{'request'.pluralize(updated)}."
  end
end

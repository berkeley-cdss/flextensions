require 'rails_helper'
require 'rake'

RSpec.describe 'requests:backfill_last_action_at' do # rubocop:disable RSpec/DescribeClass
  let(:task) { Rake::Task['requests:backfill_last_action_at'] }
  let(:decided_on) { Time.zone.local(2026, 3, 2, 9, 30) }

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('requests:backfill_last_action_at')
  end

  before { task.reenable }

  def run_task
    expect { task.invoke }.to output(/Backfilled last_action_at/).to_stdout
  end

  it 'dates a decided request by when it was last updated' do
    request = create(:request, status: 'denied')
    request.update_columns(last_action_at: nil, updated_at: decided_on) # rubocop:disable Rails/SkipsModelValidations

    run_task

    expect(request.reload.last_action_at).to eq(decided_on)
  end

  it 'leaves pending requests and requests that already have a date alone' do
    pending_request = create(:request, status: 'pending')
    pending_request.update_columns(updated_at: decided_on) # rubocop:disable Rails/SkipsModelValidations
    dated = create(:request, status: 'approved')
    dated.update_columns(last_action_at: decided_on, updated_at: decided_on + 1.day) # rubocop:disable Rails/SkipsModelValidations

    run_task

    expect(pending_request.reload.last_action_at).to be_nil
    expect(dated.reload.last_action_at).to eq(decided_on)
  end
end

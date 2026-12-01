require 'rails_helper'

# config/initializers/faultline.rb overrides a private Faultline method to turn
# off its per-line tracing. If the gem renames that method the override silently
# stops applying, so check that it exists as well as what a request does.
RSpec.describe 'Faultline tracing', type: :request do
  before do
    allow(TracePoint).to receive(:new).and_call_original
  end

  it 'overrides a method the middleware still defines' do
    expect(Faultline::Middleware.private_instance_methods(false)).to include(:with_local_variable_capture)
  end

  it 'does not trace requests' do
    get '/status/version'

    expect(response).to have_http_status(:ok)
    expect(TracePoint).not_to have_received(:new)
  end

  it 'still records the request for an unhandled error, without local variables' do
    allow_any_instance_of(HomeController).to receive(:index).and_raise(RuntimeError, 'boom')

    expect { get root_path }.to raise_error(RuntimeError, 'boom')
      .and change(Faultline::ErrorOccurrence, :count).by(1)

    occurrence = Faultline::ErrorOccurrence.last
    expect(occurrence.request_method).to eq('GET')
    expect(occurrence.request_url).to end_with('/')
    expect(occurrence.local_variables).to be_nil
    expect(TracePoint).not_to have_received(:new)
  end
end

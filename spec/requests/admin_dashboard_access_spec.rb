require 'rails_helper'

# Faultline and GoodJob are mounted engines whose controllers don't inherit from
# ApplicationController, so each resolves the signed-in user for itself
# (config/initializers/faultline.rb and good_job.rb).
RSpec.describe 'Admin dashboard access', type: :request do
  def sign_in_as(user)
    OmniAuth.config.mock_auth[:canvas] = OmniAuth::AuthHash.new(
      provider: 'canvas',
      uid: user.canvas_uid,
      info: { name: user.name, email: user.email },
      credentials: { token: 'fake-token', refresh_token: 'fake-refresh', expires_at: 1.hour.from_now.to_i }
    )
    post '/auth/canvas'
    follow_redirect!
  end

  around do |example|
    previous_test_mode = OmniAuth.config.test_mode
    previous_mock_auth = OmniAuth.config.mock_auth[:canvas]
    OmniAuth.config.test_mode = true

    example.run
  ensure
    OmniAuth.config.test_mode = previous_test_mode
    OmniAuth.config.mock_auth[:canvas] = previous_mock_auth
  end

  # `User.find_by(canvas_uid: nil)` matches this account rather than nobody, so
  # it must never be what a request without a session resolves to.
  before { User.create!(email: 'orphan@example.com', name: 'Orphan', canvas_uid: nil, admin: true) }

  describe 'Faultline' do
    it 'rejects a signed-out visitor' do
      get '/admin/faultline'

      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects a signed-in user who is not an admin' do
      sign_in_as(User.create!(email: 'user@example.com', name: 'User', canvas_uid: '1001'))
      get '/admin/faultline'

      expect(response).to have_http_status(:unauthorized)
    end

    it 'allows a signed-in admin' do
      sign_in_as(User.create!(email: 'admin@example.com', name: 'Admin', canvas_uid: '1002', admin: true))
      get '/admin/faultline'

      expect(response).to have_http_status(:ok)
    end
  end

  describe "Faultline's removed performance pages" do
    %w[performance performance/HomeController%23index traces/1 traces/1/profile].each do |page|
      it "redirects #{page} to the error list" do
        get "/admin/faultline/#{page}"

        expect(response).to redirect_to('/admin/faultline')
      end
    end
  end

  describe 'GoodJob' do
    it 'rejects a signed-out visitor' do
      get '/admin/good_job/jobs'

      expect(response).to redirect_to('/')
      expect(flash[:alert]).to eq('You must be logged in.')
    end

    it 'rejects a signed-in user who is not an admin' do
      sign_in_as(User.create!(email: 'user@example.com', name: 'User', canvas_uid: '1001'))
      get '/admin/good_job/jobs'

      expect(response).to redirect_to('/')
      expect(flash[:alert]).to eq('You are not authorized to view this page.')
    end

    it 'allows a signed-in admin' do
      sign_in_as(User.create!(email: 'admin@example.com', name: 'Admin', canvas_uid: '1002', admin: true))
      get '/admin/good_job/jobs'

      expect(response).to have_http_status(:ok)
    end
  end
end

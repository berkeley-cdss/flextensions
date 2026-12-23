Rails.application.routes.draw do
  # Faultline's performance pages query tables we have dropped (enable_apm is off
  # in config/initializers/faultline.rb), so send old links to its error list.
  get "/admin/faultline/performance(/*path)", to: redirect("/admin/faultline"), format: false
  get "/admin/faultline/traces/*path", to: redirect("/admin/faultline"), format: false
  mount Faultline::Engine, at: "/admin/faultline"
  if Rails.env.development?
    mount LetterOpenerWeb::Engine, at: "/letter_opener"
  end

  # Add rack_session_access routes for testing
  # if Rails.env.test?
  #   mount RackSessionAccess::Engine => '/rack_session'
  # end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html
  root "home#index"

  get '/help', to: redirect('https://berkeley-cdss.github.io/flextensions/')

  get 'status/health_check', to: 'status#health_check'
  get 'status/version', to: 'status#version'

  # Authentication routes
  match "/auth/:provider/callback", to: "session#omniauth_callback", as: :omniauth_callback, via: [:get, :post]
  get "/auth/failure", to: "session#omniauth_failure", as: "omniauth_failure"
  get '/logout', to: 'session#logout', as: :logout

  get '/courses', to: 'courses#index', as: 'courses'
  get '/courses/new', to: 'courses#new', as: :new_course
  get '/courses/:id', to: 'courses#show', as: :course

  resources :courses do
    member do
      post :sync_assignments
      post :sync_enrollments
      patch :bulk_update_assignments
      get :sync_status
      get :enrollments
      delete :delete
    end
    resources :requests do
      member do
        post :approve
        post :reject
        post :cancel
      end
      collection do
        post :create_for_student
        post :mass_approve
        post :mass_reject
        get :student_deadline
        get :export, to: 'requests/exports#show', defaults: { format: :csv }
      end
    end
    resources :enrollments, only: [] do
      member do
        patch :toggle_allow_extended_requests
        patch :update_notes
      end
    end
    resource :form_setting, only: [:edit, :update], path: 'settings/form'

    resource :course_settings, only: [:update], controller: :course_settings, as: :settings, path: 'settings' do
      get :approvals
      get :emails
    end
  end

  resources :assignments do
    member do
      patch :toggle_enabled
    end
  end

  namespace :api do
    draw('api/v1')
  end

  # This is protected by `require_admin` via blazer.yml
  mount Blazer::Engine, at: "admin/blazer"
  mount GoodJob::Engine, at: "admin/good_job"
end

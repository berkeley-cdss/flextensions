Rails.application.config.to_prepare do
  GoodJob::ApplicationController.class_eval do
    # Mirrors ApplicationController#current_user: always a User, with a
    # NullUser standing in for a logged-out visitor. As there, a blank session
    # must never reach the query: `find_by(canvas_uid: nil)` matches an account
    # whose canvas_uid is null, not "nobody".
    def current_user
      @current_user ||= session_user || NullUser.new
    end

    private def session_user
      canvas_uid = session[:user_id]
      return nil if canvas_uid.blank?

      User.find_by(canvas_uid: canvas_uid)
    end

    before_action :require_admin

    def require_admin
      if !current_user.logged_in?
        redirect_to '/', alert: 'You must be logged in.'
      elsif !current_user.admin?
        redirect_to '/', alert: 'You are not authorized to view this page.'
      end
    end
  end
end

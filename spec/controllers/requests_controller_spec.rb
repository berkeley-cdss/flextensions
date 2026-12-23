require 'rails_helper'

RSpec.describe RequestsController, type: :controller do
  let(:user) { User.create!(email: 'student@example.com', canvas_uid: '123', name: 'Student') }
  let(:instructor) { User.create!(email: 'instructor@example.com', canvas_uid: '566', name: 'Instructor') }
  let(:course) { create(:course, :with_staff, course_name: 'Test Course', canvas_id: '456', course_code: 'TST101') }
  let(:teacher_course) { Course.create!(course_name: 'Instructor Course', canvas_id: '999', course_code: 'INST101') }
  let(:assignment) do
    Assignment.create!(
      name: 'A1',
      course_to_lms_id: course_to_lms.id,
      due_date: 2.days.from_now,
      external_assignment_id: 'x1',
      enabled: true
    )
  end
  let(:request) { Request.create!(user:, course:, assignment:, reason: 'Need more time', requested_due_date: 4.days.from_now) }
  let(:course_to_lms) { CourseToLms.create!(course:, lms_id: 1) }

  before do
    session[:user_id] = user.canvas_uid
    FormSetting.create!(
      course: course,
      documentation_disp: 'hidden',
      custom_q1_disp: 'hidden',
      custom_q2_disp: 'hidden'
    )
    Enrollment.create!(user: user, course: course, role: 'student')
    CourseToLms.create!(course:, lms_id: 1)

    user.lms_credentials.create!(
      lms_id: 1,
      token: 'fake_token',
      refresh_token: 'fake_refresh_token',
      expire_time: 1.hour.from_now
    )
  end

  describe 'GET #index' do
    it 'renders student request index' do
      get :index, params: { course_id: course.id }
      expect(response).to render_template('requests/student_index')
    end

    it 'renders instructor request index' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: teacher_course, role: 'teacher') # or use 'ta'
      FormSetting.create!(course: teacher_course, documentation_disp: 'hidden', custom_q1_disp: 'hidden', custom_q2_disp: 'hidden')
      get :index, params: { course_id: teacher_course.id }

      expect(response).to have_http_status(:ok)
      expect(response).to render_template('requests/instructor_index')
    end

    context 'when a pending request has a failed approval attempt' do
      render_views

      it 'flags the request in the staff table' do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        request.log_action(:approval_failed, 'The extension could not be created in Canvas: HTTP 500', actor: instructor)

        get :index, params: { course_id: course.id }

        badge = Nokogiri::HTML(response.body).at_css('[data-failure-badge]')
        expect(badge.text.squish).to eq('Approval failed')
        expect(badge['title']).to eq('The extension could not be created in Canvas: HTTP 500')
      end
    end

    it 'assigns @search_query from params[:search]' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: teacher_course, role: 'teacher')
      FormSetting.create!(course: teacher_course, documentation_disp: 'hidden', custom_q1_disp: 'hidden', custom_q2_disp: 'hidden')

      get :index, params: { course_id: teacher_course.id, search: '12345', show_all: 'true' }

      expect(assigns(:search_query)).to eq('12345')
    end

    it 'assigns @search_query as nil when no search param is provided' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: teacher_course, role: 'teacher')
      FormSetting.create!(course: teacher_course, documentation_disp: 'hidden', custom_q1_disp: 'hidden', custom_q2_disp: 'hidden')

      get :index, params: { course_id: teacher_course.id }

      expect(assigns(:search_query)).to be_nil
    end
  end

  describe 'GET #show' do
    it 'renders the request details' do
      get :show, params: { course_id: course.id, id: request.id }
      expect(response).to render_template('requests/student_show')
    end

    it 'assigns @student_enrollment for instructor view' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
      instructor.lms_credentials.create!(
        lms_id: 1,
        token: 'fake_token',
        refresh_token: 'fake_refresh_token',
        expire_time: 1.hour.from_now
      )

      get :show, params: { course_id: course.id, id: request.id }
      expect(assigns(:student_enrollment)).to be_present
      expect(assigns(:student_enrollment).user).to eq(user)
    end

    it 'does not assign @student_enrollment for student view' do
      get :show, params: { course_id: course.id, id: request.id }
      expect(assigns(:student_enrollment)).to be_nil
    end

    it 'assigns a review presenter for staff' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
      instructor.lms_credentials.create!(
        lms_id: 1, token: 'fake_token', refresh_token: 'fake_refresh_token', expire_time: 1.hour.from_now
      )
      other_assignment = Assignment.create!(
        name: 'A2', course_to_lms_id: course_to_lms.id,
        due_date: 5.days.from_now, external_assignment_id: 'x2', enabled: true
      )
      prior = Request.create!(
        user:, course:, assignment: other_assignment,
        reason: 'Earlier request', requested_due_date: 7.days.from_now, status: 'approved'
      )

      get :show, params: { course_id: course.id, id: request.id }

      review = assigns(:review)
      expect(review).to be_a(RequestReviewPresenter)
      expect(review.student_requests).to include(prior)
      expect(review.student_requests).not_to include(request)
      expect(review.approved_count).to eq(1)
    end

    it 'does not assign a review presenter for a student' do
      get :show, params: { course_id: course.id, id: request.id }
      expect(assigns(:review)).to be_nil
    end

    context 'when staff review a request from a student who already has an extension' do
      render_views

      before do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        instructor.lms_credentials.create!(
          lms_id: 1, token: 'fake_token', refresh_token: 'fake_refresh_token', expire_time: 1.hour.from_now
        )
        Request.create!(user:, course:, assignment:, reason: 'Earlier',
                        requested_due_date: assignment.due_date + 1.day, status: 'approved')
      end

      it 'shows the current due date and that the request came before the extended deadline' do
        request.update!(created_at: assignment.due_date + 1.hour)

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).to include('Current Due Date (approved extension)')
        expect(response.body).to include('after original deadline')
        expect(response.body).to include('before extended deadline')
      end

      it 'flags a request submitted after the extended deadline' do
        request.update!(created_at: assignment.due_date + 2.days)

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).to include('after extended deadline')
      end
    end

    context 'when staff review a request from a student with no extension' do
      render_views

      before do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        instructor.lms_credentials.create!(
          lms_id: 1, token: 'fake_token', refresh_token: 'fake_refresh_token', expire_time: 1.hour.from_now
        )
      end

      it 'does not show a current due date or an extended-deadline badge' do
        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).not_to include('Current Due Date (approved extension)')
        expect(response.body).not_to include('extended deadline')
      end
    end

    context 'when staff view a decided request' do
      render_views

      before do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        instructor.lms_credentials.create!(
          lms_id: 1, token: 'fake_token', refresh_token: 'fake_refresh_token', expire_time: 1.hour.from_now
        )
      end

      it 'offers an Approve button, with a confirmation, on a denied request' do
        request.update!(status: 'denied')

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).to include(approve_course_request_path(course, request))
        expect(response.body).to include('This request was denied. Approving it will re-open the assignment to the selected date, and override any other requests for this assignment.')
      end

      it 'does not offer an Approve button on an approved request' do
        request.update!(status: 'approved')

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).not_to include(approve_course_request_path(course, request))
      end
    end

    context 'with entries in the action log' do
      render_views

      before do
        request.log_action(:auto_approval_skipped, 'The request is for 9 days.')
        request.log_action(:approval_failed, 'The extension could not be created in Canvas: HTTP 500', actor: instructor)
      end

      it 'shows staff the log and calls out the unresolved failure' do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')

        get :show, params: { course_id: course.id, id: request.id }

        page = Nokogiri::HTML(response.body)
        log = page.at_css('#action-log').text.squish
        expect(log).to include('Not auto-approved', 'The request is for 9 days.')
        expect(log).to include('Approval failed by Instructor', 'The extension could not be created in Canvas: HTTP 500')
        expect(page.at_css('.alert-danger').text.squish)
          .to include('Approval failed.', 'This request is still pending', 'HTTP 500')
      end

      it 'does not show a failure alert once the request has been settled' do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        request.reject(instructor)

        get :show, params: { course_id: course.id, id: request.id }

        page = Nokogiri::HTML(response.body)
        expect(page.at_css('.alert-danger')).to be_nil
        expect(page.at_css('#action-log').text).to include('Approval failed', 'Denied')
      end

      it 'does not show the log to the student' do
        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).not_to include('Action Log')
        expect(response.body).not_to include('HTTP 500')
      end
    end
  end

  describe 'GET #new' do
    it 'renders new request form' do
      get :new, params: { course_id: course.id }
      expect(response).to render_template('requests/new')
    end

    it 'renders the on-behalf-of form for staff' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')

      get :new, params: { course_id: course.id }

      expect(response).to render_template('requests/new_for_student')
    end

    context 'when two assignments in the course share a name' do
      render_views

      let(:gradescope_link) { CourseToLms.create!(course:, lms: Lms.find_by(id: 2) || create(:lms, :gradescope)) }

      before do
        Assignment.create!(name: 'Homework 1', course_to_lms: course_to_lms, due_date: 2.days.from_now,
                           external_assignment_id: 'c-hw1', enabled: true)
        Assignment.create!(name: 'Homework 1', course_to_lms: gradescope_link, due_date: 2.days.from_now,
                           external_assignment_id: 'g-hw1', enabled: true)
        Assignment.create!(name: 'Homework 2', course_to_lms: course_to_lms, due_date: 3.days.from_now,
                           external_assignment_id: 'c-hw2', enabled: true)
      end

      it 'appends the LMS name in the student dropdown' do
        get :new, params: { course_id: course.id }

        expect(response.body).to include('Homework 1 [Canvas]')
        expect(response.body).to include('Homework 1 [Gradescope]')
        expect(response.body).to include('>Homework 2<')
      end

      it 'appends the LMS name in the instructor dropdown' do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')

        get :new, params: { course_id: course.id }

        expect(response.body).to include('Homework 1 [Canvas]')
        expect(response.body).to include('Homework 1 [Gradescope]')
        expect(response.body).to include('>Homework 2<')
      end
    end

    it 'redirects a user with no role in the course' do
      other = User.create!(email: 'norole@example.com', canvas_uid: '654', name: 'No Role')
      session[:user_id] = other.canvas_uid

      get :new, params: { course_id: course.id }

      expect(response).to redirect_to(course_path(course))
      expect(flash[:alert]).to eq('You do not have access to this page.')
    end
  end

  describe 'POST #create' do
    it 'creates a request and redirects' do
      post :create, params: {
        course_id: course.id,
        request: {
          assignment_id: assignment.id,
          reason: 'Sick',
          requested_due_date: Date.tomorrow.to_s,
          due_time: '10:00'
        }
      }
      expect(response).to redirect_to(course_request_path(course, Request.last))
      expect(flash[:notice]).to include('submitted')
    end

    context 'with auto-approval enabled' do
      let(:canvas_facade_instance) { CanvasFacade.new('fake_token') }
      let(:override_double) { instance_double(Lmss::Canvas::Override, id: 'override-1') }

      before do
        course.course_settings.update!(
          enable_extensions: true,
          auto_approve_days: 5,
          max_auto_approve: 3
        )

        assignment.update(due_date: 1.day.from_now)

        allow(SystemUserService).to receive(:ensure_auto_approval_user_exists).and_return(instructor)
        allow(CanvasFacade).to receive(:from_user).and_return(canvas_facade_instance)
        allow(canvas_facade_instance).to receive(:provision_extension).and_return(override_double)
      end

      it 'auto-approves eligible requests' do
        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: 3.days.from_now.to_s,
            due_time: '10:00'
          }
        }

        created_request = Request.last
        expect(created_request.status).to eq('approved')
        expect(created_request.auto_approved).to be true
        expect(response).to redirect_to(course_request_path(course, created_request))
        expect(flash[:notice]).to include('approved')
      end

      it 'submits without auto-approval when extension is too long' do
        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: 10.days.from_now.to_s,
            due_time: '10:00'
          }
        }

        created_request = Request.last
        expect(created_request.status).not_to eq('approved')
        expect(created_request.auto_approved).to be_falsey
        expect(response).to redirect_to(course_request_path(course, created_request))
        expect(flash[:notice]).to include('submitted')
      end

      it 'redirects when auto-approval is disabled' do
        CourseSettings.update(course.course_settings.id, enable_extensions: false)
        course.reload

        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: 3.days.from_now.to_s,
            due_time: '10:00'
          }
        }

        # Should redirect with the appropriate message
        expect(response).to redirect_to(courses_path)
        expect(flash[:alert]).to eq('Extensions are not enabled for this course.')
        expect(Request.last).to be_nil # No request should be created
      end

      it 'submits without auto-approval when max approvals reached' do
        CourseSettings.update(course.course_settings.id, max_auto_approve: 1)

        # Create a pre-existing approved request
        Request.create!(
          user: user,
          course: course,
          assignment: assignment,
          reason: 'Previous request',
          requested_due_date: 3.days.from_now,
          status: 'approved',
          auto_approved: true
        )

        allow_any_instance_of(Request).to receive(:process_created_request).and_call_original

        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: 3.days.from_now.to_s,
            due_time: '10:00'
          }
        }

        created_request = Request.order(:created_at).last
        expect(response).to redirect_to(course_request_path(course, created_request))
        expect(flash[:notice]).to include('submitted')
      end
    end

    it 're-renders new if the request is invalid' do
      post :create, params: {
        course_id: course.id,
        request: {
          assignment_id: '',   # Missing assignment ID
          reason: '',          # Missing reason
          requested_due_date: ''
        }
      }

      expect(response).to have_http_status(:ok)
      expect(response).to render_template(:new)
      expect(flash[:alert]).to eq('There was a problem submitting your request.')
    end

    it 're-renders with enabled assignments from every linked LMS, not just Canvas' do
      Lms.find_or_create_by(id: 2, lms_name: 'Gradescope')
      gradescope_lms = CourseToLms.create!(course: course, lms_id: 2)
      gradescope_assignment = Assignment.create!(
        name: 'GS1', external_assignment_id: 'gs1', course_to_lms_id: gradescope_lms.id,
        due_date: 2.days.from_now, enabled: true
      )

      post :create, params: {
        course_id: course.id,
        request: { assignment_id: '', reason: '', requested_due_date: '' }
      }

      expect(response).to render_template(:new)
      expect(assigns(:assignments)).to include(gradescope_assignment)
    end
  end

  describe "with the student's own deadline" do
    let(:pensive_link) { CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123') }
    let(:due_date) { Time.zone.parse('2027-01-29 23:59') }
    let(:section_due_date) { due_date + 2.days }
    let(:assignment) do
      Assignment.create!(name: 'HW', course_to_lms: pensive_link, external_assignment_id: 'hw1', enabled: true, due_date: due_date)
    end
    let(:other_student) { create(:user, name: 'Other') }

    before do
      allow(StudentDeadline).to receive(:for).with(assignment, user)
                                             .and_return(StudentDeadline.new(due_date: section_due_date, late_due_date: nil))
    end

    it 'returns it for the request form' do
      get :student_deadline, params: { course_id: course.id, assignment_id: assignment.id }

      expect(response.parsed_body).to eq('due_date' => 'Sun, Jan 31, 2027 at 11:59pm', 'late_due_date' => nil)
    end

    it "does not let a student look up someone else's" do
      get :student_deadline, params: { course_id: course.id, assignment_id: assignment.id, user_id: other_student.id }

      expect(StudentDeadline).to have_received(:for).with(assignment, user)
    end

    it 'lets staff look up students in the course only' do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')

      get :student_deadline, params: { course_id: course.id, assignment_id: assignment.id, user_id: user.id }
      expect(response).to have_http_status(:ok)

      get :student_deadline, params: { course_id: course.id, assignment_id: assignment.id, user_id: other_student.id }
      expect(response).to have_http_status(:not_found)
    end

    it 'saves it on a new request' do
      post :create, params: { course_id: course.id, request: { assignment_id: assignment.id, reason: 'r',
                                                              requested_due_date: '2027-02-01', due_time: '23:59' } }

      expect(Request.last).to have_attributes(student_due_date: section_due_date, extension_days: 1)
    end

    context 'when staff review the request' do
      render_views

      it "shows it next to the assignment's main due date" do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        request.update!(requested_due_date: due_date + 3.days, student_due_date: section_due_date)

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).to include('Sun, Jan 31, 2027 11:59pm', 'main due date, Fri, Jan 29, 2027 11:59pm')
      end
    end
  end

  describe 'GET #edit' do
    let(:assignment) do
      Assignment.create!(
        name: 'Assignment 1',
        external_assignment_id: 'a1',
        due_date: 1.day.from_now,
        course_to_lms_id: CourseToLms.create!(course: course, lms_id: 1).id, enabled: true
      )
    end
    let(:request_record) do
      Request.create!(
        assignment: assignment,
        course: course,
        user: user,
        reason: 'Need more time',
        requested_due_date: 3.days.from_now
      )
    end

    it 'assigns the request and selected assignment' do
      get :edit, params: { course_id: course.id, id: request_record.id }

      expect(response).to have_http_status(:ok)
      expect(assigns(:request)).to eq(request_record)
      expect(assigns(:selected_assignment)).to eq(assignment)
      expect(assigns(:assignments)).to eq([ assignment ])
      expect(response).to render_template(:edit)
    end

    it 'redirects if request is not found' do
      get :edit, params: { course_id: course.id, id: '9999' }

      expect(response).to redirect_to(course_path(course))
      expect(flash[:alert]).to eq('Request not found.')
    end
  end

  describe 'PATCH #update' do
    it 'updates request and redirects' do
      patch :update, params: {
        course_id: course.id,
        id: request.id,
        request: {
          reason: 'Updated reason',
          requested_due_date: Date.tomorrow.to_s,
          due_time: '12:00'
        }
      }
      expect(response).to redirect_to(course_request_path(course, request))
      expect(flash[:notice]).to include('updated')
    end

    it 'does not reassign the request to a different assignment' do
      other_assignment = Assignment.create!(
        name: 'A2',
        course_to_lms_id: course_to_lms.id,
        due_date: 5.days.from_now,
        external_assignment_id: 'x2',
        enabled: true
      )

      patch :update, params: {
        course_id: course.id,
        id: request.id,
        request: {
          assignment_id: other_assignment.id,
          reason: 'Updated reason',
          requested_due_date: Date.tomorrow.to_s,
          due_time: '12:00'
        }
      }

      expect(response).to redirect_to(course_request_path(course, request))
      expect(request.reload.assignment_id).to eq(assignment.id)
    end
  end

  describe 'POST #cancel' do
    before do
      session[:user_id] = user.canvas_uid
      Enrollment.create!(user: user, course: course, role: 'student')
    end

    it 'cancels the request and updates its status to denied' do
      post :cancel, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:notice]).to match(/Request canceled successfully./i)
      expect(request.reload.status).to eq('denied')
    end

    it 'redirects if the request is not found' do
      post :cancel, params: { course_id: course.id, id: '9999' }

      expect(response).to redirect_to(course_path(course))
      expect(flash[:alert]).to eq('Request not found.')
    end

    it 'does not cancel a request if it fails to update' do
      allow_any_instance_of(Request).to receive(:reject).and_return(false)

      post :cancel, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:alert]).to match('Failed to cancel the request.')
      expect(request.reload.status).not_to eq('denied')
    end
  end

  describe 'POST #approve' do
    before do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
      instructor.lms_credentials.create!(
        lms_id: 1,
        token: 'instructor_token',
        refresh_token: 'instructor_refresh',
        expire_time: 1.hour.from_now
      )
      FormSetting.create!(
        course: course,
        documentation_disp: 'hidden',
        custom_q1_disp: 'hidden',
        custom_q2_disp: 'hidden'
      )

      # stub out Canvas bits so that your Request#approve never blows up.
      # The assignment endpoint provides the base due date (override_assignment_dates=false).
      stub_request(:get,  "#{ENV.fetch('CANVAS_URL', nil)}/api/v1/courses/456/assignments/x1")
        .with(headers: { 'Authorization' => 'Bearer instructor_token' }, query: hash_including({}))
        .to_return(
          status: 200,
          body: { id: 'x1', due_at: '2025-01-15T23:59:00Z' }.to_json,
          headers: { 'Content-Type' => 'application/json' }
        )

      stub_request(:get,  "#{ENV.fetch('CANVAS_URL', nil)}/api/v1/courses/456/assignments/x1/overrides")
        .with(headers: { 'Authorization' => 'Bearer instructor_token' }, query: hash_including({}))
        .to_return(status: 200, body: '[]', headers: {})

      stub_request(:post, "#{ENV.fetch('CANVAS_URL', nil)}/api/v1/courses/456/assignments/x1/overrides")
        .with(headers: { 'Authorization' => 'Bearer instructor_token' })
        .to_return(
          status: 200,
          body: { id: 'override-1' }.to_json,
          headers: { 'Content-Type' => 'application/json' }
        )
    end

    it 'approves a pending request' do
      allow_any_instance_of(Request).to receive(:approve).and_return(true)

      post :approve, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:notice]).to match(/approved/i)
    end

    it 'returns JSON success when approving via AJAX' do
      post :approve, params: { course_id: course.id, id: request.id }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:ok)
      expect(payload['success']).to be(true)
      expect(payload['new_status']).to eq('approved')
      expect(payload['pending_count']).to be_a(Integer)
      expect(payload['message']).to match(/approved/i)
    end

    it 'returns JSON error when approval fails via AJAX' do
      allow_any_instance_of(Request).to receive(:approve).and_return(false)

      post :approve, params: { course_id: course.id, id: request.id }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:unprocessable_content)
      expect(payload['success']).to be(false)
      expect(payload['message']).to match(/failed/i)
    end

    it 'leaves the request pending, logs the failure, and reports it when Canvas refuses' do
      stub_request(:post, "#{ENV.fetch('CANVAS_URL', nil)}/api/v1/courses/456/assignments/x1/overrides")
        .with(headers: { 'Authorization' => 'Bearer instructor_token' })
        .to_return(status: 500, body: '{}', headers: { 'Content-Type' => 'application/json' })

      post :approve, params: { course_id: course.id, id: request.id }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:unprocessable_content)
      expect(payload['failure']).to include('Canvas could not save the extension (HTTP 500)')
      request.reload
      expect(request.status).to eq('pending')
      expect(request.unresolved_failure.message).to eq(payload['failure'])
    end

    it 'records the approval in the action log' do
      post :approve, params: { course_id: course.id, id: request.id }, format: :json

      expect(request.reload.action_log_entries.last).to have_attributes(label: 'Approved', actor_name: 'Instructor')
    end

    it 'approves a previously denied request' do
      request.update!(status: 'denied')
      allow_any_instance_of(Request).to receive(:approve).and_return(true)

      post :approve, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:notice]).to match(/approved/i)
    end

    it 'does not approve a request that is already approved' do
      request.update!(status: 'approved')

      post :approve, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(course_path(course))
      expect(flash[:alert]).to match(/pending or denied/i)
    end
  end

  describe 'POST #reject' do
    before do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
      FormSetting.create!(course: course, documentation_disp: 'hidden', custom_q1_disp: 'hidden', custom_q2_disp: 'hidden')
    end

    it 'rejects a pending request' do
      post :reject, params: { course_id: course.id, id: request.id }
      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:notice]).to match(/denied/i)
    end

    it 'shows error if rejection fails' do
      allow_any_instance_of(Request).to receive(:reject).and_return(false)
      post :reject, params: { course_id: course.id, id: request.id }
      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:alert]).to match(/failed/i)
    end

    it 'returns JSON success when rejecting via AJAX' do
      post :reject, params: { course_id: course.id, id: request.id }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:ok)
      expect(payload['success']).to be(true)
      expect(payload['new_status']).to eq('denied')
      expect(payload['pending_count']).to be_a(Integer)
      expect(payload['message']).to match(/denied/i)
    end

    it 'returns JSON error when rejection fails via AJAX' do
      allow_any_instance_of(Request).to receive(:reject).and_return(false)

      post :reject, params: { course_id: course.id, id: request.id }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:unprocessable_content)
      expect(payload['success']).to be(false)
      expect(payload['message']).to match(/failed/i)
    end
  end

  describe 'POST #mass_approve' do
    let!(:pending_request_one) do
      Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: 4.days.from_now,
        status: 'pending'
      )
    end
    let!(:pending_request_two) do
      Request.create!(
        user: User.create!(email: 'student2@example.com', canvas_uid: '124', name: 'Student Two'),
        course: course,
        assignment: assignment,
        reason: 'Still need more time',
        requested_due_date: 5.days.from_now,
        status: 'pending'
      )
    end

    before do
      Lms.find_or_create_by(id: 1) { |l| l.lms_name = 'Canvas'; l.use_auth_token = true }
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
      instructor.lms_credentials.create!(
        lms_id: 1,
        token: 'instructor_token',
        refresh_token: 'instructor_refresh',
        expire_time: 1.hour.from_now
      )

      fake_lms_user_facade = instance_double(CanvasFacade)
      fake_lms_facade = class_double(CanvasFacade, student_deadlines?: false, from_user: fake_lms_user_facade)
      allow_any_instance_of(Assignment).to receive(:lms_facade).and_return(fake_lms_facade)
      allow_any_instance_of(Request).to receive(:approve) do |request_record, _lms_user_facade, processed_user|
        request_record.update!(status: 'approved', last_processed_by_user_id: processed_user.id)
        true
      end
    end

    it 'approves selected requests and returns processed IDs' do
      post :mass_approve, params: {
        course_id: course.id,
        request_ids: [ pending_request_one.id, pending_request_two.id ]
      }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:ok)
      expect(payload['success']).to be(true)
      expect(payload['new_status']).to eq('approved')
      expect(payload['processed_ids']).to contain_exactly(pending_request_one.id, pending_request_two.id)
      expect(pending_request_one.reload.status).to eq('approved')
      expect(pending_request_two.reload.status).to eq('approved')
    end

    it 'reports why each failed request failed' do
      allow_any_instance_of(Request).to receive(:approve) do |request_record, _lms_user_facade, processed_user|
        if request_record == pending_request_two
          request_record.log_action(:approval_failed, 'The extension could not be created in Canvas: HTTP 500', actor: processed_user)
          false
        else
          request_record.update!(status: 'approved', last_processed_by_user_id: processed_user.id)
          true
        end
      end

      post :mass_approve, params: {
        course_id: course.id,
        request_ids: [ pending_request_one.id, pending_request_two.id ]
      }, format: :json

      payload = response.parsed_body
      expect(payload['processed_ids']).to eq([ pending_request_one.id ])
      expect(payload['failed_ids']).to eq([ pending_request_two.id ])
      expect(payload['failures']).to eq(pending_request_two.id.to_s => 'The extension could not be created in Canvas: HTTP 500')
      expect(pending_request_two.reload.status).to eq('pending')
    end

    it 'returns an error when no request IDs are provided' do
      post :mass_approve, params: { course_id: course.id, request_ids: [] }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:unprocessable_content)
      expect(payload['success']).to be(false)
      expect(payload['message']).to match(/select at least one/i)
    end
  end

  describe 'POST #mass_reject' do
    let!(:pending_request_one) do
      Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: 4.days.from_now,
        status: 'pending'
      )
    end
    let!(:pending_request_two) do
      Request.create!(
        user: User.create!(email: 'student3@example.com', canvas_uid: '125', name: 'Student Three'),
        course: course,
        assignment: assignment,
        reason: 'Still need more time',
        requested_due_date: 5.days.from_now,
        status: 'pending'
      )
    end

    before do
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')
    end

    it 'rejects selected requests and returns processed IDs' do
      post :mass_reject, params: {
        course_id: course.id,
        request_ids: [ pending_request_one.id, pending_request_two.id ]
      }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:ok)
      expect(payload['success']).to be(true)
      expect(payload['new_status']).to eq('denied')
      expect(payload['processed_ids']).to contain_exactly(pending_request_one.id, pending_request_two.id)
      expect(pending_request_one.reload.status).to eq('denied')
      expect(pending_request_two.reload.status).to eq('denied')
    end

    it 'returns an error when selected requests are no longer pending' do
      pending_request_one.update!(status: 'approved')
      pending_request_two.update!(status: 'denied')

      post :mass_reject, params: {
        course_id: course.id,
        request_ids: [ pending_request_one.id, pending_request_two.id ]
      }, format: :json

      payload = response.parsed_body
      expect(response).to have_http_status(:unprocessable_content)
      expect(payload['success']).to be(false)
      expect(payload['message']).to match(/no pending requests/i)
    end
  end

  describe 'Pending requests handling' do
    let(:course) { Course.create!(course_name: 'Test Course', canvas_id: '1234', course_code: 'TST123') }
    let(:user) { User.create!(name: 'Test User', canvas_uid: '5678', email: 'test@example.com') }
    let(:assignment) { Assignment.create!(name: 'Assignment 1', external_assignment_id: 'a1', course_to_lms_id: CourseToLms.create!(course: course, lms_id: 1).id, enabled: true, due_date: 2.days.from_now) }

    before do
      session[:user_id] = user.canvas_uid
      Enrollment.create!(user: user, course: course, role: 'student')

      # Configure course settings for auto-approval
      course.course_settings.update!(
        enable_extensions: true,
        auto_approve_days: 3,
        max_auto_approve: 5
      )

      # Set up form settings
      FormSetting.create!(
        course: course,
        documentation_disp: 'hidden',
        custom_q1_disp: 'hidden',
        custom_q2_disp: 'hidden'
      )

      # Create LMS
      Lms.find_or_create_by(id: 1, lms_name: 'Canvas', use_auth_token: true)
    end

    it 'filters out assignments with pending requests from the form' do
      # Create a pending request for the assignment
      Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: assignment.due_date + 1.day,
        status: 'pending'
      )

      # Get the new request form
      get :new, params: { course_id: course.id }

      # The assignment with a pending request should not be in the list
      expect(assigns(:assignments)).not_to include(assignment)
    end

    it 'redirects to the existing request if user tries to create a new one for an assignment with pending request' do
      # Create a pending request for the assignment
      pending_request = Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: assignment.due_date + 1.day,
        status: 'pending'
      )

      # Try to access the new request form with this assignment
      get :new, params: { course_id: course.id, assignment_id: assignment.id }

      # Should redirect to the existing request
      expect(response).to redirect_to(course_request_path(course, pending_request))
    end

    it 'prevents creating a new request for an assignment with a pending request' do
      # Create a pending request for the assignment
      Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: assignment.due_date + 1.day,
        status: 'pending'
      )

      # Try to create a new request for the same assignment
      post :create, params: {
        course_id: course.id,
        request: {
          assignment_id: assignment.id,
          reason: 'Another reason',
          requested_due_date: (assignment.due_date + 2.days).to_s,
          due_time: '12:00'
        }
      }

      # Should redirect and not create a new request
      expect(response).to redirect_to(course_requests_path(course))
      expect(flash[:alert]).to include('already have a pending request')
    end
  end

  describe 'Auto-approval for edited requests' do
    let(:course) { Course.create!(course_name: 'Test Course', canvas_id: '1234', course_code: 'TST123') }
    let(:user) { User.create!(name: 'Test User', canvas_uid: '5678', email: 'test@example.com') }
    let(:assignment) { Assignment.create!(name: 'Assignment 1', external_assignment_id: 'a1', course_to_lms_id: CourseToLms.create!(course: course, lms_id: 1).id, enabled: true, due_date: 2.days.from_now) }
    let(:request_record) do
      Request.create!(
        user: user,
        course: course,
        assignment: assignment,
        reason: 'Need more time',
        requested_due_date: assignment.due_date + 1.day,
        status: 'pending'
      )
    end

    before do
      session[:user_id] = user.canvas_uid
      Enrollment.create!(user: user, course: course, role: 'student')

      # Configure course settings for auto-approval
      course.course_settings.update!(
        enable_extensions: true,
        auto_approve_days: 3,
        max_auto_approve: 5
      )

      # Set up form settings
      FormSetting.create!(
        course: course,
        documentation_disp: 'hidden',
        custom_q1_disp: 'hidden',
        custom_q2_disp: 'hidden'
      )

      # Create LMS
      Lms.find_or_create_by(id: 1, lms_name: 'Canvas', use_auth_token: true)

      # Create credentials for user
      user.lms_credentials.create!(
        lms_id: 1,
        token: 'fake_token',
        refresh_token: 'fake_refresh_token',
        expire_time: 1.hour.from_now
      )
    end

    it 'attempts auto-approval when editing a pending request' do
      # Mock the auto-approval method
      expect_any_instance_of(Request).to receive(:try_auto_approval).and_return(true)

      # Update the request
      patch :update, params: {
        course_id: course.id,
        id: request_record.id,
        request: {
          reason: 'Updated reason',
          requested_due_date: (assignment.due_date + 2.days).to_s,
          due_time: '12:00'
        }
      }

      # Should redirect with appropriate message
      expect(response).to redirect_to(course_request_path(course, request_record))
      expect(flash[:notice]).to include('updated and has been approved')
    end

    it 'does not auto-approve if conditions are not met' do
      # Mock the auto-approval method to return false
      expect_any_instance_of(Request).to receive(:try_auto_approval).and_return(false)

      # Update the request
      patch :update, params: {
        course_id: course.id,
        id: request_record.id,
        request: {
          reason: 'Updated reason',
          requested_due_date: (assignment.due_date + 4.days).to_s, # Beyond auto-approval threshold
          due_time: '12:00'
        }
      }

      # Should redirect with standard update message
      expect(response).to redirect_to(course_request_path(course, request_record))
      expect(flash[:notice]).to include('successfully updated')
      expect(flash[:notice]).not_to include('has been approved')
    end
  end

  describe 'Mass-assignment and IDOR protections' do
    let(:other_user) { User.create!(email: 'other@example.com', canvas_uid: '777', name: 'Other Student') }
    let(:foreign_course) { create(:course, course_name: 'Foreign Course', canvas_id: '888', course_code: 'FOR101') }
    let(:foreign_assignment) { foreign_course.assignments.first }

    describe 'POST #create' do
      it 'ignores user_id in params and assigns the request to the current user' do
        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00',
            user_id: other_user.id
          }
        }

        expect(Request.last.user).to eq(user)
        expect(Request.last.user).not_to eq(other_user)
      end

      it 'treats an assignment from another course as an invalid request' do
        post :create, params: {
          course_id: course.id,
          request: {
            assignment_id: foreign_assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00'
          }
        }

        expect(response).to render_template(:new)
        expect(flash[:alert]).to include('problem submitting your request')
        expect(Request.last).to be_nil
      end
    end

    describe 'PATCH #update' do
      it 'ignores an attempt to reassign the assignment and keeps the original' do
        original_assignment_id = request.assignment_id

        patch :update, params: {
          course_id: course.id,
          id: request.id,
          request: {
            assignment_id: foreign_assignment.id,
            reason: 'Updated reason',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '12:00'
          }
        }

        expect(response).to redirect_to(course_request_path(course, request))
        expect(request.reload.assignment_id).to eq(original_assignment_id)
        expect(request.reason).to eq('Updated reason')
      end
    end

    describe "another student's request" do
      let(:other_student) { User.create!(email: 'other-owner@example.com', canvas_uid: '903', name: 'Other Owner') }
      let(:others_request) do
        Request.create!(user: other_student, course: course, assignment: assignment, reason: 'Theirs', requested_due_date: 3.days.from_now)
      end

      before { Enrollment.create!(user: other_student, course: course, role: 'student') }

      it 'is not viewable via #show' do
        get :show, params: { course_id: course.id, id: others_request.id }

        expect(response).to redirect_to(course_path(course))
        expect(flash[:alert]).to eq('Request not found.')
      end

      it 'is not editable via #update' do
        patch :update, params: {
          course_id: course.id,
          id: others_request.id,
          request: { reason: 'Hijacked', requested_due_date: Date.tomorrow.to_s, due_time: '12:00' }
        }

        expect(response).to redirect_to(course_path(course))
        expect(flash[:alert]).to eq('Request not found.')
        expect(others_request.reload.reason).to eq('Theirs')
      end

      it 'is not cancelable via #cancel' do
        post :cancel, params: { course_id: course.id, id: others_request.id }

        expect(response).to redirect_to(course_path(course))
        expect(flash[:alert]).to eq('Request not found.')
        expect(others_request.reload.status).to eq('pending')
      end
    end

    describe 'POST #create_for_student' do
      let(:enrolled_student) { User.create!(email: 'enrolled@example.com', canvas_uid: '901', name: 'Enrolled Student') }
      let(:unenrolled_student) { User.create!(email: 'unenrolled@example.com', canvas_uid: '902', name: 'Unenrolled Student') }

      before do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
      end

      it 'rejects filing on behalf of a student who is not enrolled in the course' do
        post :create_for_student, params: {
          course_id: course.id,
          request: {
            user_id: unenrolled_student.id,
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00'
          }
        }

        expect(response).to redirect_to(new_course_request_path(course))
        expect(flash[:alert]).to include('not enrolled')
        expect(Request.where(user: unenrolled_student)).to be_empty
      end

      it 'rejects filing for a user id that does not exist' do
        post :create_for_student, params: {
          course_id: course.id,
          request: {
            user_id: 0,
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00'
          }
        }

        expect(response).to redirect_to(new_course_request_path(course))
        expect(flash[:alert]).to include('not enrolled')
      end

      it 'creates a request for an enrolled student' do
        Enrollment.create!(user: enrolled_student, course: course, role: 'student')

        post :create_for_student, params: {
          course_id: course.id,
          request: {
            user_id: enrolled_student.id,
            assignment_id: assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00'
          }
        }

        expect(Request.last.user).to eq(enrolled_student)
      end

      it 'treats an assignment from another course as an invalid request' do
        Enrollment.create!(user: enrolled_student, course: course, role: 'student')

        post :create_for_student, params: {
          course_id: course.id,
          request: {
            user_id: enrolled_student.id,
            assignment_id: foreign_assignment.id,
            reason: 'Sick',
            requested_due_date: Date.tomorrow.to_s,
            due_time: '10:00'
          }
        }

        expect(response).to render_template(:new_for_student)
        expect(flash[:alert]).to include('problem submitting the request')
        expect(Request.where(user: enrolled_student)).to be_empty
      end
    end
  end

  describe 'staff-only actions' do
    before do
      Enrollment.create!(user: user, course: course, role: 'student')
    end

    it 'forbids a student from approving a request' do
      post :approve, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to include('do not have access')
      expect(request.reload.status).to eq('pending')
    end

    it 'forbids a student from rejecting a request' do
      post :reject, params: { course_id: course.id, id: request.id }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to include('do not have access')
      expect(request.reload.status).to eq('pending')
    end

    it 'forbids a student from mass-approving' do
      post :mass_approve, params: { course_id: course.id, request_ids: [ request.id ] }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to include('do not have access')
    end

    it 'forbids a student from filing a request on behalf of another student' do
      post :create_for_student, params: {
        course_id: course.id,
        request: { user_id: user.id, assignment_id: assignment.id, reason: 'x', requested_due_date: Date.tomorrow.to_s, due_time: '10:00' }
      }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to include('do not have access')
    end
  end

  describe 'access control' do
    it 'redirects to the courses list when the course does not exist' do
      get :index, params: { course_id: 0 }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to eq('Course not found.')
    end

    it 'blocks students when extensions are disabled for the course' do
      course.course_settings.update!(enable_extensions: false)

      get :index, params: { course_id: course.id }

      expect(response).to redirect_to(courses_path)
      expect(flash[:alert]).to eq('Extensions are not enabled for this course.')
    end

    it 'still allows staff when extensions are disabled' do
      course.course_settings.update!(enable_extensions: false)
      session[:user_id] = instructor.canvas_uid
      Enrollment.create!(user: instructor, course: course, role: 'teacher')

      get :index, params: { course_id: course.id }

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'when the class deadline moved past a request' do
    render_views

    before do
      request
      assignment.update!(due_date: 20.days.from_now)
    end

    context 'as a student' do
      it 'shows 0 days on the request page and says the LMS may still use the earlier date' do
        request.update!(status: 'approved')

        get :show, params: { course_id: course.id, id: request.id }

        expect(assigns(:number_of_days)).to eq(0)
        expect(response.body).to include('this extension no longer adds any time', 'Canvas may still be using')
      end

      it 'shows 0 days in the request list' do
        get :index, params: { course_id: course.id }

        expect(response.body).not_to match(/>\s*-\d+\s*</)
      end

      it 'asks them to choose a later date on a pending request' do
        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).to include('Edit it to choose a later date')
      end

      it 'says nothing on a denied request' do
        request.update!(status: 'denied')

        get :show, params: { course_id: course.id, id: request.id }

        expect(response.body).not_to include('no longer later than')
      end
    end

    context 'as staff' do
      let(:lms_facade) { instance_double(CanvasFacade, provision_extension: nil) }

      before do
        session[:user_id] = instructor.canvas_uid
        Enrollment.create!(user: instructor, course: course, role: 'teacher')
        allow(CanvasFacade).to receive(:from_user).and_return(lms_facade)
        allow(lms_facade).to receive(:is_a?).and_return(false)
      end

      it 'disables approval and explains why on the request page' do
        get :show, params: { course_id: course.id, id: request.id }

        page = Capybara.string(response.body)
        expect(page).to have_button('Approve', disabled: true)
        expect(page).to have_button('Deny', disabled: false)
        expect(page).to have_text("this request can't be approved")
      end

      it 'asks staff to check Canvas for an approved extension' do
        request.update!(status: 'approved')

        get :show, params: { course_id: course.id, id: request.id }

        expect(Capybara.string(response.body)).to have_text("Canvas may still be using this earlier date for this student. Please check the student's date in Canvas")
      end

      it 'does not show a negative count in the request list' do
        get :index, params: { course_id: course.id }

        expect(response.body).not_to match(/>\s*-\d+\s*</)
      end

      it 'refuses to approve it and leaves the LMS alone' do
        post :approve, params: { course_id: course.id, id: request.id }

        expect(request.reload.status).to eq('pending')
        expect(lms_facade).not_to have_received(:provision_extension)
        expect(flash[:alert]).to include('not later than')
      end

      it 'counts it as failed in a mass approval' do
        post :mass_approve, params: { course_id: course.id, request_ids: [ request.id ] }, format: :json

        expect(response.parsed_body['failed_ids']).to contain_exactly(request.id)
        expect(response.parsed_body['message']).to include("1 request can't be approved because the requested date is not later")
        expect(request.reload.status).to eq('pending')
        expect(lms_facade).not_to have_received(:provision_extension)
      end
    end
  end
end

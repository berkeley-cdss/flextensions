# == Schema Information
#
# Table name: requests
#
#  id                        :bigint           not null, primary key
#  action_log                :jsonb            not null
#  auto_approved             :boolean          default(FALSE), not null
#  custom_q1                 :text
#  custom_q2                 :text
#  documentation             :text
#  last_action_at            :datetime
#  reason                    :text
#  requested_due_date        :datetime
#  status                    :enum             default("pending"), not null
#  student_due_date          :datetime
#  student_late_due_date     :datetime
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  assignment_id             :bigint           not null
#  course_id                 :bigint           not null
#  external_extension_id     :string
#  last_processed_by_user_id :bigint
#  user_id                   :bigint           not null
#
# Indexes
#
#  index_requests_on_assignment_id              (assignment_id)
#  index_requests_on_auto_approved              (auto_approved)
#  index_requests_on_course_id                  (course_id)
#  index_requests_on_last_processed_by_user_id  (last_processed_by_user_id)
#  index_requests_on_user_id                    (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (assignment_id => assignments.id)
#  fk_rails_...  (course_id => courses.id)
#  fk_rails_...  (last_processed_by_user_id => users.id)
#  fk_rails_...  (user_id => users.id)
#
require 'rails_helper'

RSpec.describe Request, type: :model do
  # TODO: consider refactoring the tests to make these a little easier to work with.
  let(:user) { create(:user, email: 'student@example.com', name: 'Student', student_id: 'S12345') }
  let(:instructor) { create(:user, email: 'instructor@example.com', name: 'Instructor') }
  let(:course) { create(:course, :with_students, :with_staff, course_name: 'Test Course', canvas_id: '789', course_code: 'TST101') }
  let(:assignment) do
    Assignment.create!(
      name: 'Assignment 1',
      course_to_lms_id: course.course_to_lms(1).id,
      external_assignment_id: 'ext1',
      enabled: true,
      due_date: 2.days.from_now
    )
  end
  let(:course_settings) do
    course.course_settings.tap do |cs|
      cs.update!(
        enable_extensions: true,
        auto_approve_days: 3,
        max_auto_approve: 2
      )
    end
  end
  let(:request) do
    described_class.create!(
      user: user,
      course: course,
      assignment: assignment,
      reason: 'Need more time',
      requested_due_date: 4.days.from_now
    )
  end

  before do
    Enrollment.create!(user: user, course: course, role: 'student')
    user.lms_credentials.create!(
      lms_id: 1,
      token: 'fake_token',
      refresh_token: 'fake_refresh_token',
      expire_time: 1.hour.from_now
    )
  end

  describe 'validations' do
    it 'validates presence of requested_due_date' do
      request = described_class.new(reason: 'Test')
      expect(request.valid?).to be false
      expect(request.errors[:requested_due_date]).to include("can't be blank")
    end

    it 'validates presence of reason' do
      request = described_class.new(requested_due_date: 1.day.from_now)
      expect(request.valid?).to be false
      expect(request.errors[:reason]).to include("can't be blank")
    end
  end

  describe 'associations' do
    it 'belongs to course' do
      expect(request.course).to eq(course)
    end

    it 'belongs to assignment' do
      expect(request.assignment).to eq(assignment)
    end

    it 'belongs to user' do
      expect(request.user).to eq(user)
    end

    it 'can belong to last_processed_by_user' do
      request.update(last_processed_by_user: instructor)
      expect(request.last_processed_by_user).to eq(instructor)
    end
  end

  describe '.merge_date_and_time!' do
    it 'combines date and time into a single datetime' do
      params = {
        requested_due_date: '2023-05-15',
        due_time: '14:30'
      }

      described_class.merge_date_and_time!(params)

      expect(params[:requested_due_date]).to be_a(Time)
      expect(params[:requested_due_date].strftime('%Y-%m-%d %H:%M')).to eq('2023-05-15 14:30')
    end

    it 'does nothing if requested_due_date is missing' do
      params = { due_time: '14:30' }
      original_params = params.dup

      described_class.merge_date_and_time!(params)

      expect(params).to eq(original_params)
    end

    it 'does nothing if due_time is missing' do
      params = { requested_due_date: '2023-05-15' }
      original_params = params.dup

      described_class.merge_date_and_time!(params)

      expect(params).to eq(original_params)
    end
  end

  describe '#calculate_days_difference' do
    it 'calculates the difference in days between requested due date and assignment due date' do
      request = described_class.new(
        requested_due_date: assignment.due_date + 3.days,
        assignment: assignment
      )

      expect(request.calculate_days_difference).to eq(3)
    end
  end

  describe '#extension_days' do
    before { request }

    it 'counts the days past the current due date' do
      expect(request.extension_days).to eq(2)
    end

    it 'is 0 once the class deadline moves past the request, never negative' do
      assignment.update!(due_date: 20.days.from_now)

      expect(request.reload.extension_days).to eq(0)
    end

    it 'is nil when the assignment has no due date' do
      assignment.update!(due_date: nil, enabled: false)

      expect(request.reload.extension_days).to be_nil
    end

    it 'is nil without a requested date' do
      expect(described_class.new(assignment: assignment).extension_days).to be_nil
    end
  end

  describe '#extends_current_deadline?' do
    before { request }

    it 'is true while the requested date is later' do
      expect(request.extends_current_deadline?).to be(true)
    end

    it 'is false once the due date reaches the requested date' do
      assignment.update!(due_date: request.requested_due_date)

      expect(request.reload.extends_current_deadline?).to be(false)
    end

    it 'is true when the assignment has no due date to compare with' do
      assignment.update!(due_date: nil, enabled: false)

      expect(request.reload.extends_current_deadline?).to be(true)
    end
  end

  describe '#auto_approval_eligible_for_course?' do
    context 'when course settings allow auto approval' do
      before { course_settings }

      it 'returns true' do
        expect(request.auto_approval_eligible_for_course?).to be true
      end
    end

    context 'when extensions are disabled' do
      before do
        course_settings.update(enable_extensions: false)
      end

      it 'returns false' do
        expect(request.auto_approval_eligible_for_course?).to be false
      end
    end

    context 'when auto_approve_days is zero' do
      before do
        course_settings.update(auto_approve_days: 0)
      end

      it 'returns false' do
        expect(request.auto_approval_eligible_for_course?).to be false
      end
    end

    context 'when auto_approve_days is zero but auto_approve_extended_request_days is positive' do
      before do
        course_settings.update(auto_approve_days: 0, auto_approve_extended_request_days: 7)
      end

      it 'returns true' do
        expect(request.auto_approval_eligible_for_course?).to be true
      end
    end

    context 'when both auto_approve_days and auto_approve_extended_request_days are zero' do
      before do
        course_settings.update(auto_approve_days: 0, auto_approve_extended_request_days: 0)
      end

      it 'returns false' do
        expect(request.auto_approval_eligible_for_course?).to be false
      end
    end
  end

  describe '#eligible_for_auto_approval?' do
    context 'when all conditions are met' do
      it 'returns true' do
        course_settings # ensure auto-approval settings are configured
        expect(request.eligible_for_auto_approval?).to be true
      end
    end

    context 'when auto_approve_days is zero' do
      before do
        course_settings.update(auto_approve_days: 0)
      end

      it 'returns false' do
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when requested extension is too long' do
      # before do
      #   # course_settings.update(auto_approve_days: 1)
      # end

      it 'returns false' do
        request.update(requested_due_date: assignment.due_date + 5.days)
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when requested date is before assignment due date' do
      let(:early_request) do
        described_class.create!(
          user: user,
          course: course,
          assignment: assignment,
          reason: 'Need more time',
          requested_due_date: assignment.due_date - 1.day
        )
      end

      it 'returns false' do
        expect(early_request.eligible_for_auto_approval?).to be false
      end
    end

    context 'minimum hours before deadline' do
      let(:near_assignment) do
        Assignment.create!(
          name: 'Near Assignment',
          course_to_lms_id: course.course_to_lms(1).id,
          external_assignment_id: 'ext-near',
          enabled: true,
          due_date: 1.hour.from_now
        )
      end
      let(:near_request) do
        described_class.create!(
          user: user,
          course: course,
          assignment: near_assignment,
          reason: 'Need more time',
          requested_due_date: near_assignment.due_date + 2.days
        )
      end

      before { course_settings } # ensure settings exist

      it 'auto-approves when enabled with 0 hours and the deadline has not passed' do
        course_settings.update(enable_min_hours_before_deadline: true, min_hours_before_deadline: 0)
        expect(request.eligible_for_auto_approval?).to be true
      end

      it 'does not auto-approve when fewer than the required hours remain before the deadline' do
        course_settings.update(enable_min_hours_before_deadline: true, min_hours_before_deadline: 24)
        expect(near_request.eligible_for_auto_approval?).to be false
      end

      it 'auto-approves when more than the required hours remain before the deadline' do
        course_settings.update(enable_min_hours_before_deadline: true, min_hours_before_deadline: 24)
        # default assignment is due in 2 days (48 hours)
        expect(request.eligible_for_auto_approval?).to be true
      end

      it 'ignores the deadline window when the setting is disabled' do
        course_settings.update(enable_min_hours_before_deadline: false, min_hours_before_deadline: 24)
        expect(near_request.eligible_for_auto_approval?).to be true
      end

      it 'does not auto-approve once the deadline has passed even with 0 hours' do
        course_settings.update(enable_min_hours_before_deadline: true, min_hours_before_deadline: 0)
        near_assignment.update!(due_date: 1.hour.ago)
        near_request.update!(requested_due_date: 2.days.from_now)
        expect(near_request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when user has reached max auto approvals' do
      before do
        course_settings.update(max_auto_approve: 1)
        # Create a previously approved request that was auto-approved
        described_class.create!(
          user: user,
          course: course,
          assignment: assignment,
          reason: 'Previous request',
          requested_due_date: 3.days.from_now,
          status: 'approved',
          auto_approved: true
        )
      end

      it 'returns false' do
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when student has allow_extended_requests and requests more than auto_approve_days' do
      before do
        course_settings.update(auto_approve_days: 3, auto_approve_extended_request_days: 7)
        Enrollment.find_by(user: user, course: course).update!(allow_extended_requests: true)
      end

      it 'returns true when within extended request days' do
        request.update(requested_due_date: assignment.due_date + 5.days)
        expect(request.eligible_for_auto_approval?).to be true
      end

      it 'returns false when exceeding extended request days' do
        request.update(requested_due_date: assignment.due_date + 8.days)
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when student has allow_extended_requests but extended days are disabled (0)' do
      before do
        course_settings.update(auto_approve_days: 2, auto_approve_extended_request_days: 0)
        Enrollment.find_by(user: user, course: course).update!(allow_extended_requests: true)
      end

      it 'falls back to the standard auto_approve_days window' do
        request.update(requested_due_date: assignment.due_date + 2.days)
        expect(request.eligible_for_auto_approval?).to be true
      end

      it 'still rejects requests beyond the standard window' do
        request.update(requested_due_date: assignment.due_date + 3.days)
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when student does not have allow_extended_requests' do
      before do
        course_settings.update(auto_approve_days: 3, auto_approve_extended_request_days: 7)
        Enrollment.find_by(user: user, course: course).update!(allow_extended_requests: false)
      end

      it 'returns false when exceeding standard auto_approve_days' do
        request.update(requested_due_date: assignment.due_date + 5.days)
        expect(request.eligible_for_auto_approval?).to be false
      end

      it 'returns true when within standard auto_approve_days' do
        request.update(requested_due_date: assignment.due_date + 2.days)
        expect(request.eligible_for_auto_approval?).to be true
      end
    end

    context 'when student requests exactly the max extended days' do
      before do
        course_settings.update(auto_approve_days: 3, auto_approve_extended_request_days: 7)
        Enrollment.find_by(user: user, course: course).update!(allow_extended_requests: true)
      end

      it 'returns true at the boundary' do
        request.update(requested_due_date: assignment.due_date + 7.days)
        expect(request.eligible_for_auto_approval?).to be true
      end
    end

    context 'when both auto_approve_days and auto_approve_extended_request_days are zero' do
      before do
        course_settings.update(auto_approve_days: 0, auto_approve_extended_request_days: 0)
      end

      it 'returns false' do
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when user has no enrollment record' do
      before do
        course_settings.update(auto_approve_days: 3, auto_approve_extended_request_days: 7)
        Enrollment.find_by(user: user, course: course).destroy
      end

      it 'returns false for all requests' do
        request.update(requested_due_date: assignment.due_date + 2.days)
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when extended student hits max_auto_approve limit' do
      before do
        course_settings.update(auto_approve_days: 3, auto_approve_extended_request_days: 7, max_auto_approve: 1)
        Enrollment.find_by(user: user, course: course).update!(allow_extended_requests: true)
        described_class.create!(
          user: user,
          course: course,
          assignment: assignment,
          reason: 'Previous request',
          requested_due_date: 3.days.from_now,
          status: 'approved',
          auto_approved: true
        )
      end

      it 'returns false despite being within extended days' do
        request.update(requested_due_date: assignment.due_date + 5.days)
        expect(request.eligible_for_auto_approval?).to be false
      end
    end

    context 'when max_auto_approve is zero (unlimited)' do
      before do
        course_settings.update(max_auto_approve: 0)
        # Create several previously approved requests
        3.times do |i|
          described_class.create!(
            user: user,
            course: course,
            assignment: assignment,
            reason: "Previous request #{i}",
            requested_due_date: 3.days.from_now,
            status: 'approved'
          )
        end
      end

      it 'returns true regardless of previous approvals' do
        expect(request.eligible_for_auto_approval?).to be true
      end
    end
  end

  describe '#auto_approval_ineligibility' do
    before { course_settings }

    def request_for(days:)
      described_class.create!(user: user, course: course, assignment: assignment, reason: 'Need more time',
                              requested_due_date: assignment.due_date + days.days)
    end

    it 'is nil when the request meets every rule' do
      expect(request_for(days: 2).auto_approval_ineligibility).to be_nil
    end

    it 'explains a request for more days than the course auto-approves' do
      expect(request_for(days: 5).auto_approval_ineligibility)
        .to eq('The request is for 5 days, more than the 3 days this course auto-approves for this student.')
    end

    it 'explains a requested date that is not after the due date' do
      expect(request_for(days: -1).auto_approval_ineligibility)
        .to eq("The requested due date is not after the assignment's due date.")
    end

    it 'explains a student who has used up their auto-approved extensions' do
      2.times do
        described_class.create!(user: user, course: course, assignment: assignment, reason: 'Earlier',
                                requested_due_date: assignment.due_date + 1.day, status: 'approved', auto_approved: true)
      end

      expect(request_for(days: 2).auto_approval_ineligibility)
        .to eq('The student has already used all 2 of the auto-approved extensions this course allows.')
    end

    it 'explains a request made too close to the deadline' do
      course_settings.update!(enable_min_hours_before_deadline: true, min_hours_before_deadline: 72)

      expect(request_for(days: 2).auto_approval_ineligibility)
        .to eq('The course only auto-approves requests made at least 72 hours before the assignment deadline.')
    end

    it 'explains a request made after the deadline' do
      course_settings.update!(enable_min_hours_before_deadline: true, min_hours_before_deadline: 0)
      assignment.update!(due_date: 1.hour.ago)

      expect(request_for(days: 2).auto_approval_ineligibility).to eq('The assignment deadline has already passed.')
    end

    it 'explains a student who is not enrolled' do
      Enrollment.where(user: user, course: course).destroy_all

      expect(request_for(days: 2).auto_approval_ineligibility).to eq('The student is not enrolled in this course.')
    end
  end

  describe '#try_auto_approval' do
    let(:canvas_facade) { instance_double(CanvasFacade) }

    before do
      allow(CanvasFacade).to receive(:new).and_return(canvas_facade)
    end

    it 'logs nothing for a course that does not auto-approve' do
      course.course_settings.update!(enable_extensions: true, auto_approve_days: 0, auto_approve_extended_request_days: 0)

      expect(request.try_auto_approval(user)).to be false
      expect(request.reload.action_log).to be_empty
    end

    it 'logs the rule a real request fell outside of' do
      course_settings
      too_long = described_class.create!(user: user, course: course, assignment: assignment, reason: 'Need more time',
                                         requested_due_date: assignment.due_date + 6.days)

      expect(too_long.try_auto_approval(user)).to be false

      entry = too_long.reload.action_log_entries.last
      expect(entry.label).to eq('Not auto-approved')
      expect(entry.message).to include('The request is for 6 days')
      expect(too_long.unresolved_failure).to be_nil
    end

    context 'when auto approval is eligible and successful' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil, auto_approve: true)
      end

      it 'returns true' do
        expect(request.try_auto_approval(nil)).to be true
      end

      it 'calls auto_approve with a canvas_facade' do
        expect(request).to receive(:auto_approve).with(canvas_facade, via: an_instance_of(User))
        request.try_auto_approval(user)
      end
    end

    context 'when request is not eligible for auto approval' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true,
                                           auto_approval_ineligibility: 'The request is for 9 days.')
      end

      it 'returns false' do
        expect(request.try_auto_approval(user)).to be false
      end

      it 'logs why the request was not auto-approved' do
        request.try_auto_approval(user)

        entry = request.reload.action_log_entries.last
        expect(entry.label).to eq('Not auto-approved')
        expect(entry.message).to eq('The request is for 9 days.')
        expect(entry).not_to be_failure
      end

      it 'does not call auto_approve' do
        expect(request).not_to receive(:auto_approve)
        request.try_auto_approval(user)
      end
    end

    # The production failure mode: staff synced from the Canvas roster have no
    # stored credentials, so no staff token is available to post the approval.
    context 'when no staff user has Canvas credentials' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil)
        course.staff_users.each { |staff| staff.lms_credentials.destroy_all }
      end

      it 'returns false and leaves the request pending' do
        expect(request.try_auto_approval(nil)).to be false
        expect(request.reload.status).to eq('pending')
      end

      it 'logs the reason the auto-approval was skipped' do
        allow(Rails.logger).to receive(:warn)
        request.try_auto_approval(nil)
        expect(Rails.logger).to have_received(:warn).with(/no staff member has connected a Canvas account/)
      end

      it 'records why auto-approval broke down' do
        request.try_auto_approval(nil)
        expect(request.auto_approval_breakdown).to include('no staff member has connected')
      end

      it 'logs the breakdown as a failure staff need to resolve' do
        request.try_auto_approval(nil)

        failure = request.reload.unresolved_failure
        expect(failure.label).to eq('Auto-approval failed')
        expect(failure.message).to include('met the auto-approval rules, but no staff member has connected a Canvas account')
      end

      it 'does not call auto_approve' do
        expect(request).not_to receive(:auto_approve)
        request.try_auto_approval(nil)
      end
    end

    context "when the first staff user's token cannot be refreshed" do
      let(:stale_staff) { course.staff_users.first }
      let(:working_staff) { course.staff_users.second }

      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil, auto_approve: true)
        allow(course).to receive(:staff_users_for_auto_approval).and_return([ stale_staff, working_staff ])
        allow(stale_staff).to receive(:ensure_fresh_canvas_token!).and_return(nil)
        allow(working_staff).to receive(:ensure_fresh_canvas_token!).and_return('fresh_token')
      end

      it 'falls back to the next staff user and approves' do
        expect(request.try_auto_approval(user)).to be true
        expect(request.auto_approval_breakdown).to be_nil
      end

      it 'only calls auto_approve once' do
        expect(request).to receive(:auto_approve).once.and_return(true)
        request.try_auto_approval(user)
      end
    end

    context 'when the LMS rejects the approval for the first staff user' do
      let(:removed_staff) { course.staff_users.first }
      let(:working_staff) { course.staff_users.second }

      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil)
        allow(course).to receive(:staff_users_for_auto_approval).and_return([ removed_staff, working_staff ])
        allow(removed_staff).to receive(:ensure_fresh_canvas_token!).and_return('token_without_course_access')
        allow(working_staff).to receive(:ensure_fresh_canvas_token!).and_return('fresh_token')
      end

      it 'falls back to the next staff user and approves' do
        allow(request).to receive(:auto_approve).and_return(false, true)
        expect(request.try_auto_approval(user)).to be true
        expect(request.auto_approval_breakdown).to be_nil
      end

      it 'logs the rejection and then the approval that went through' do
        allow(CanvasFacade).to receive(:new).and_call_original
        failing_facade = CanvasFacade.new('token_without_course_access')
        working_facade = CanvasFacade.new('fresh_token')
        allow(CanvasFacade).to receive(:from_user).with(removed_staff).and_return(failing_facade)
        allow(CanvasFacade).to receive(:from_user).with(working_staff).and_return(working_facade)
        allow(failing_facade).to receive(:provision_extension)
          .and_raise(CanvasFacade::CanvasAPIError, 'Canvas could not save the extension (HTTP 401)')
        allow(working_facade).to receive(:provision_extension).and_return(instance_double(Lmss::Canvas::Override, id: 'override-1'))

        expect(request.try_auto_approval(user)).to be true

        failed, approved = request.reload.action_log_entries.last(2)
        expect(failed.label).to eq('Approval failed')
        expect(failed.message).to eq("The extension could not be created in Canvas using #{removed_staff.name}'s access: " \
                                     'Canvas could not save the extension (HTTP 401)')
        expect(approved.label).to eq('Auto-approved')
        expect(request.unresolved_failure).to be_nil
      end
    end

    context 'when every staff Canvas token is unusable' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil)
        staff = course.staff_users
        staff.each do |staff_user|
          allow(staff_user).to receive(:ensure_fresh_canvas_token!).and_return(nil)
        end
        allow(course).to receive(:staff_users_for_auto_approval).and_return(staff)
      end

      it 'returns false and records why auto-approval broke down' do
        expect(request.try_auto_approval(user)).to be false
        expect(request.auto_approval_breakdown).to include('Canvas access is currently working')
      end

      it 'logs the breakdown, naming the staff whose Canvas access could not be refreshed' do
        request.try_auto_approval(user)

        failure = request.reload.unresolved_failure
        expect(failure.label).to eq('Auto-approval failed')
        expect(failure.message).to include("no staff member's Canvas access is currently working")
        expect(failure.message).to include("Canvas access could not be refreshed for #{course.staff_users.map(&:name).to_sentence}.")
      end

      it 'does not call auto_approve' do
        expect(request).not_to receive(:auto_approve)
        request.try_auto_approval(user)
      end
    end

    context 'when the first staff enrollment has no credentials but another staff user does' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil, auto_approve: true)
        course.enrollments.where(role: Enrollment.staff_roles).order(:id).first.user.lms_credentials.destroy_all
      end

      it 'still auto-approves using the credentialed staff user' do
        expect(request).to receive(:auto_approve).with(canvas_facade, via: an_instance_of(User))
        expect(request.try_auto_approval(nil)).to be true
      end
    end

    context 'when the staff token is expiring and cannot be refreshed' do
      before do
        allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil)
        course.staff_users.each { |staff| staff.lms_credentials.each { |cred| cred.update!(expire_time: 1.minute.from_now) } }
        allow_any_instance_of(LmsCredential).to receive(:refresh!).and_return(nil)
      end

      it 'returns false rather than posting to Canvas with a stale token' do
        expect(request).not_to receive(:auto_approve)
        expect(request.try_auto_approval(nil)).to be false
      end
    end
  end

  describe '#process_created_request' do
    before do
      course.course_settings.update!(slack_webhook_url: 'https://hooks.slack.com/services/TEST')
      allow(SlackNotifier).to receive(:notify).and_return(true)
    end

    it 'warns course staff in Slack when auto-approval broke down' do
      allow(request).to receive_messages(auto_approval_eligible_for_course?: true, auto_approval_ineligibility: nil)
      allow(course).to receive(:staff_users_for_auto_approval).and_return([])

      request.process_created_request(user)

      expect(SlackNotifier).to have_received(:notify).with(a_string_including(':warning:'), anything)
    end

    it 'does not warn when the request is pending for ordinary reasons' do
      allow(request).to receive(:try_auto_approval).and_return(false)

      request.process_created_request(user)

      expect(SlackNotifier).to have_received(:notify) do |message, _url|
        expect(message).not_to include(':warning:')
      end
    end

    it 'sends the student a submission confirmation' do
      allow(request).to receive(:try_auto_approval).and_return(false)
      allow(request).to receive(:send_submission_confirmation)

      request.process_created_request(user)

      expect(request).to have_received(:send_submission_confirmation)
    end
  end

  describe '#auto_approve' do
    let(:canvas_facade) { instance_double(CanvasFacade) }

    before do
      allow(request).to receive(:approve).and_return(true)
    end

    it 'calls approve with the system user, marking the approval automatic' do
      system_user = SystemUserService.ensure_auto_approval_user_exists
      expect(request).to receive(:approve).with(canvas_facade, system_user, auto_approved: true, via: instructor)
      request.auto_approve(canvas_facade, via: instructor)
    end

    # TODO: Consider whether this kind of a case is worth testing / can even happen.
    context 'when the system user does not exist yet' do
      before do
        # Remove any existing system user to test creation
        User.find_by(email: SystemUserService::AUTO_APPROVAL_EMAIL)&.destroy
      end

      it 'creates a system user' do
        expect {
          request.auto_approve(canvas_facade)
        }.to change { User.where(email: SystemUserService::AUTO_APPROVAL_EMAIL).count }.by(1)
      end
    end

    context 'when approve returns false' do
      before do
        allow(request).to receive(:approve).and_return(false)
      end

      it 'returns false' do
        expect(request.auto_approve(canvas_facade)).to be false
      end
    end
  end

  describe '#approve' do
    let(:lms_facade) { CanvasFacade.new('fake_token') }
    let(:provisioned_override) { instance_double(Lmss::Canvas::Override, id: 'override-1') }
    let(:mock_date_calculator) { instance_double(AssignmentDateCalculator) }

    before do
      allow(lms_facade).to receive(:provision_extension).and_return(provisioned_override)
    end

    context 'when the class deadline has moved past the requested date' do
      before do
        request
        assignment.update!(due_date: 10.days.from_now, late_due_date: 12.days.from_now)
        request.reload
      end

      it 'does not approve the request' do
        expect(request.approve(lms_facade, instructor)).to be(false)
        expect(request.reload.status).to eq('pending')
      end

      it 'does not write anything to the LMS' do
        request.approve(lms_facade, instructor)

        expect(lms_facade).not_to have_received(:provision_extension)
      end

      it 'tells staff why' do
        request.approve(lms_facade, instructor)

        expect(request.errors.full_messages.to_sentence).to include("can't be approved", 'not later than', 'choose a later date')
      end
    end

    it 'provisions an extension through the LMS facade using AssignmentDateCalculator' do
      allow(mock_date_calculator).to receive(:calculate).and_return({
        release_date: nil,
        due_date: request.requested_due_date,
        late_due_date: nil
      })
      allow(request).to receive(:date_calculator).and_return(mock_date_calculator)
      request.approve(lms_facade, instructor)

      expect(lms_facade).to have_received(:provision_extension).with(
        course.canvas_id,
        user.canvas_uid.to_i,
        assignment.external_assignment_id,
        request.requested_due_date.iso8601,
        nil
      )
    end

    it 'passes calculated late due date from AssignmentDateCalculator to the LMS facade' do
      late_due_date = 5.days.from_now
      allow(mock_date_calculator).to receive(:calculate).and_return({
        release_date: nil,
        due_date: request.requested_due_date,
        late_due_date: late_due_date
      })
      allow(request).to receive(:date_calculator).and_return(mock_date_calculator)
      request.approve(lms_facade, instructor)

      expect(lms_facade).to have_received(:provision_extension).with(
        course.canvas_id,
        user.canvas_uid.to_i,
        assignment.external_assignment_id,
        request.requested_due_date.iso8601,
        late_due_date.iso8601
      )
    end

    it 'marks the request as approved and records metadata' do
      expect(request.approve(lms_facade, instructor)).to be(true)

      expect(request.status).to eq('approved')
      expect(request.last_processed_by_user_id).to eq(instructor.id)
      expect(request.external_extension_id).to eq('override-1')
    end

    it 'does not approve the request when the LMS returns no extension' do
      allow(lms_facade).to receive(:provision_extension).and_return(nil)

      expect(request.approve(lms_facade, instructor)).to be(false)
      expect(request.errors[:base]).to include('The LMS did not confirm that the extension was created')
      expect(request.reload.status).to eq('pending')
    end

    it 'adds an error and returns false when provisioning fails' do
      allow(lms_facade).to receive(:provision_extension).and_raise(StandardError.new('boom'))

      expect(request.approve(lms_facade, instructor)).to be(false)
      expect(request.errors[:base]).to include('Failed to provision extension in LMS.')
      expect(request.errors[:base]).to include('boom')
      expect(request.status).to eq('pending')
    end

    it 'logs the approval once the LMS has confirmed it' do
      freeze_time do
        request.approve(lms_facade, instructor)

        entry = request.reload.action_log_entries.last
        expect(entry.label).to eq('Approved')
        expect(entry.actor_name).to eq('Instructor')
        expect(entry.at).to eq(Time.current)
        expect(entry.message).to include('Extension created in Canvas')
      end
    end

    it 'records an automatic approval as such, naming whose LMS access was used' do
      system_user = SystemUserService.ensure_auto_approval_user_exists

      expect(request.approve(lms_facade, system_user, auto_approved: true, via: instructor)).to be(true)

      request.reload
      expect(request.auto_approved).to be(true)
      entry = request.action_log_entries.last
      expect(entry.label).to eq('Auto-approved')
      expect(entry.message).to include("using Instructor's access")
    end

    it 'leaves the saved request untouched and logs the failure when provisioning fails' do
      allow(lms_facade).to receive(:provision_extension).and_raise(StandardError.new('boom'))

      request.approve(lms_facade, instructor)

      request.reload
      expect(request.status).to eq('pending')
      expect(request.last_processed_by_user_id).to be_nil
      failure = request.unresolved_failure
      expect(failure.label).to eq('Approval failed')
      expect(failure.actor_name).to eq('Instructor')
      expect(failure.message).to eq('The extension could not be created in Canvas: boom')
    end

    it 'does not update the request until the LMS has answered' do
      status_during_provisioning = nil
      allow(lms_facade).to receive(:provision_extension) do
        status_during_provisioning = described_class.find(request.id).status
        provisioned_override
      end

      request.approve(lms_facade, instructor)

      expect(status_during_provisioning).to eq('pending')
      expect(request.reload.status).to eq('approved')
    end

    it 'reports a failure when the LMS succeeded but the request could not be saved' do
      # An old record that no longer passes validation.
      request.update_column(:reason, nil) # rubocop:disable Rails/SkipsModelValidations

      expect(request.approve(lms_facade, instructor)).to be(false)

      request.reload
      expect(request.status).to eq('pending')
      expect(request.unresolved_failure.message).to include('but the request could not be saved as approved')
    end

    it 'returns false and records an error when facade does not support provisioning' do
      unsupported_facade = Object.new

      expect(request.approve(unsupported_facade, instructor)).to be(false)
      expect(request.errors[:base]).to include('Failed to provision extension in LMS.')
      expect(request.errors[:base].join(' ')).to include('Unsupported LMS Facade: Object')
    end

    context 'with Pensive facade' do
      let(:pensive_facade) { PensiveFacade.new }

      it 'identifies the student by email and stores the extension id' do
        CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123')
        override = Lmss::Pensive::Override.new('student_email' => user.email, 'extension' => { 'extension_id' => 'hw1:s1' })
        allow(pensive_facade).to receive(:provision_extension).and_return(override)

        expect(request.approve(pensive_facade, instructor)).to be(true)

        expect(pensive_facade).to have_received(:provision_extension)
          .with('abc123', user.email, assignment.external_assignment_id, request.requested_due_date.iso8601, anything)
        expect(request.reload).to have_attributes(status: 'approved', external_extension_id: 'hw1:s1')
      end

      it 'sends the late deadline only when it is being extended' do
        assignment.update!(late_due_date: assignment.due_date + 10.days)
        allow(pensive_facade).to receive(:provision_extension).and_return(nil)

        course.course_settings.update!(extend_late_due_date: false)
        described_class.find(request.id).approve(pensive_facade, instructor)
        expect(pensive_facade).to have_received(:provision_extension).with(any_args, nil)

        course.course_settings.update!(extend_late_due_date: true)
        extended = described_class.find(request.id)
        extended.approve(pensive_facade, instructor)
        expect(pensive_facade).to have_received(:provision_extension).with(any_args, extended.calculate_new_late_due_date.iso8601)
      end
    end

    context 'with Gradescope facade' do
      let(:gradescope_facade) { GradescopeFacade.new }
      let(:gs_override) { instance_double(Lmss::Gradescope::Override, id: 'gs-override-1') }

      before do
        # Link the course to Gradescope so course.gradescope_id is present
        CourseToLms.create!(course: course, lms_id: GRADESCOPE_LMS_ID, external_course_id: 'gs-course-123')
        allow(gradescope_facade).to receive(:provision_extension).and_return(gs_override)
      end

      it 'logs the reason Gradescope gave when it refuses the extension' do
        allow(gradescope_facade).to receive(:provision_extension)
          .and_raise(GradescopeFacade::GradescopeAPIError, 'Student student@example.com was not found in the Gradescope course')

        expect(request.approve(gradescope_facade, instructor)).to be(false)

        request.reload
        expect(request.status).to eq('pending')
        expect(request.unresolved_failure.message).to include('Student student@example.com was not found in the Gradescope course')
      end

      it 'provisions an extension through Gradescope with email identifier' do
        allow(mock_date_calculator).to receive(:calculate).and_return({
          release_date: nil,
          due_date: request.requested_due_date,
          late_due_date: nil
        })
        allow(request).to receive(:date_calculator).and_return(mock_date_calculator)
        request.approve(gradescope_facade, instructor)

        expect(gradescope_facade).to have_received(:provision_extension).with(
          course.gradescope_id,
          user.email,
          assignment.external_assignment_id,
          request.requested_due_date.iso8601,
          nil
        )
      end

      it 'passes calculated late due date from AssignmentDateCalculator to Gradescope facade' do
        late_due_date = 5.days.from_now
        allow(mock_date_calculator).to receive(:calculate).and_return({
          release_date: nil,
          due_date: request.requested_due_date,
          late_due_date: late_due_date
        })
        allow(request).to receive(:date_calculator).and_return(mock_date_calculator)
        request.approve(gradescope_facade, instructor)

        expect(gradescope_facade).to have_received(:provision_extension).with(
          course.gradescope_id,
          user.email,
          assignment.external_assignment_id,
          request.requested_due_date.iso8601,
          late_due_date.iso8601
        )
      end

      it 'marks the request as approved and records Gradescope metadata' do
        allow(mock_date_calculator).to receive(:calculate).and_return({
          release_date: nil,
          due_date: request.requested_due_date,
          late_due_date: nil
        })
        allow(request).to receive(:date_calculator).and_return(mock_date_calculator)
        expect(request.approve(gradescope_facade, instructor)).to be(true)

        expect(request.status).to eq('approved')
        expect(request.last_processed_by_user_id).to eq(instructor.id)
        expect(request.external_extension_id).to eq('gs-override-1')
      end

      it 'does not approve the request when Gradescope returns no extension' do
        allow(gradescope_facade).to receive(:provision_extension).and_return(nil)
        allow(mock_date_calculator).to receive(:calculate).and_return({
          release_date: nil,
          due_date: request.requested_due_date,
          late_due_date: nil
        })
        allow(request).to receive(:date_calculator).and_return(mock_date_calculator)

        expect(request.approve(gradescope_facade, instructor)).to be(false)
        expect(request.reload.status).to eq('pending')
      end
    end
  end

  describe '#reject' do
    it 'updates the request status to denied' do
      request.reject(instructor)
      expect(request.status).to eq('denied')
    end

    it 'sets the last_processed_by_user_id' do
      request.reject(instructor)
      expect(request.last_processed_by_user_id).to eq(instructor.id)
    end

    it 'logs who denied the request' do
      request.reject(instructor)

      entry = request.reload.action_log_entries.last
      expect(entry.label).to eq('Denied')
      expect(entry.actor_name).to eq('Instructor')
    end

    it 'logs a student withdrawing their own request as a cancellation' do
      request.reject(user)

      entry = request.reload.action_log_entries.last
      expect(entry.label).to eq('Canceled')
      expect(entry.actor_name).to eq('Student')
    end

    it 'returns false and logs nothing when the request cannot be saved' do
      request.update_column(:reason, nil) # rubocop:disable Rails/SkipsModelValidations

      expect(request.reject(instructor)).to be(false)

      expect(request.status).to eq('pending')
      request.reload
      expect(request.status).to eq('pending')
      expect(request.action_log).to be_empty
    end
  end

  describe '#supersede' do
    before { course.course_settings.update!(enable_emails: true) }

    it 'denies the request, noting it was replaced, without emailing the student' do
      approved = described_class.create!(user: user, course: course, assignment: assignment,
                                         reason: 'Earlier', requested_due_date: 4.days.from_now, status: 'approved')
      allow(EmailService).to receive(:send_email)

      expect(approved.supersede(instructor)).to be(true)

      approved.reload
      expect(approved.status).to eq('denied')
      expect(approved.last_processed_by_user_id).to eq(instructor.id)
      expect(approved.action_log_entries.last.message).to include('Replaced by a new request')
      expect(EmailService).not_to have_received(:send_email)
    end
  end

  describe '#pending?' do
    it 'is true for a pending request' do
      expect(request.pending?).to be(true)
    end

    it 'is false once the request is approved or denied' do
      request.update!(status: 'denied')
      expect(request.pending?).to be(false)
    end
  end

  describe '#approvable?' do
    it 'is true for a pending request' do
      expect(request.approvable?).to be(true)
    end

    it 'is true for a denied request, so staff can reverse a denial' do
      request.update!(status: 'denied')
      expect(request.approvable?).to be(true)
    end

    it 'is false for an approved request' do
      request.update!(status: 'approved')
      expect(request.approvable?).to be(false)
    end
  end

  describe 'last_action_at' do
    let(:lms_facade) { CanvasFacade.new('fake_token') }

    it 'is blank until the request is decided' do
      expect(request.last_action_at).to be_nil
    end

    it 'is set when the request is approved' do
      allow(lms_facade).to receive(:provision_extension).and_return(instance_double(Lmss::Canvas::Override, id: 'override-1'))

      freeze_time do
        request.approve(lms_facade, instructor)

        expect(request.reload.last_action_at).to eq(Time.current)
      end
    end

    it 'is set when the request is denied' do
      freeze_time do
        request.reject(instructor)

        expect(request.reload.last_action_at).to eq(Time.current)
      end
    end

    it 'is not moved by changes that leave the status alone' do
      request.reject(instructor)
      decided_at = request.reload.last_action_at

      travel_to(1.day.from_now) { request.update!(reason: 'Edited afterwards') }

      expect(request.reload.last_action_at).to eq(decided_at)
    end

    it 'moves again when the decision is changed' do
      request.reject(instructor)

      travel_to(1.day.from_now) do
        request.update!(status: 'approved')
        expect(request.reload.last_action_at).to eq(Time.current.change(usec: 0))
      end
    end

    it 'is not moved by a failed attempt to approve' do
      allow(lms_facade).to receive(:provision_extension).and_raise(StandardError, 'boom')
      request.reject(instructor)
      decided_at = request.reload.last_action_at

      travel_to(1.day.from_now) { request.approve(lms_facade, instructor) }

      expect(request.reload.last_action_at).to eq(decided_at)
    end
  end

  describe '#decided_at' do
    it 'is when the request was last approved or denied' do
      request.reject(instructor)

      expect(request.decided_at).to eq(request.last_action_at)
    end

    it 'falls back to updated_at when the status was written around the model' do
      request.update_columns(status: 'denied') # rubocop:disable Rails/SkipsModelValidations

      expect(request.last_action_at).to be_nil
      expect(request.decided_at).to eq(request.updated_at)
    end
  end

  describe '.pending' do
    it 'returns only requests in the pending status' do
      pending = request
      denied = described_class.create!(user: user, course: course, assignment: assignment,
                                       reason: 'x', requested_due_date: 4.days.from_now, status: 'denied')

      expect(described_class.pending).to include(pending)
      expect(described_class.pending).not_to include(denied)
    end
  end

  describe '#approve_by' do
    let(:lms_facade) { class_double(CanvasFacade, student_deadlines?: false) }
    let(:user_facade) { instance_double(CanvasFacade) }

    it 'provisions through the assignment LMS facade on behalf of the acting user' do
      allow(assignment).to receive(:lms_facade).and_return(lms_facade)
      allow(request).to receive(:assignment).and_return(assignment)
      allow(lms_facade).to receive(:from_user).with(instructor).and_return(user_facade)
      allow(request).to receive(:approve).with(user_facade, instructor).and_return(true)

      expect(request.approve_by(instructor)).to be(true)
      expect(lms_facade).to have_received(:from_user).with(instructor)
    end

    it 'logs the failure when the LMS cannot be used on the staff member\'s behalf' do
      instructor.lms_credentials.destroy_all

      expect(request.approve_by(instructor)).to be(false)

      request.reload
      expect(request.status).to eq('pending')
      expect(request.errors[:base]).to include('Cannot find Canvas token for user')
      expect(request.unresolved_failure.message).to include('Cannot find Canvas token for user')
    end

    it 'returns false without approving when the assignment has no LMS facade' do
      allow(assignment).to receive(:lms_facade).and_return(nil)
      allow(request).to receive(:assignment).and_return(assignment)

      expect(request).not_to receive(:approve)
      expect(request.approve_by(instructor)).to be(false)
    end
  end

  describe '#date_calculator' do
    it 'returns an AssignmentDateCalculator instance' do
      expect(request.date_calculator).to be_a(AssignmentDateCalculator)
    end

    it 'passes assignment, request, and course_settings to the calculator' do
      course_settings
      calculator = request.date_calculator
      expect(calculator.assignment).to eq(request.assignment)
      expect(calculator.request).to eq(request)
      expect(calculator.course_settings).to eq(course.course_settings)
    end

    it 'memoizes the calculator instance' do
      first_call = request.date_calculator
      second_call = request.date_calculator
      expect(first_call).to be(second_call)
    end
  end

  describe '#calculate_new_late_due_date' do
    it 'delegates to AssignmentDateCalculator#late_due_date' do
      mock_calculator = instance_double(AssignmentDateCalculator)
      expected_date = 5.days.from_now
      allow(mock_calculator).to receive(:late_due_date).and_return(expected_date)
      allow(request).to receive(:date_calculator).and_return(mock_calculator)

      expect(request.calculate_new_late_due_date).to eq(expected_date)
    end

    # Integration tests to ensure the delegation works correctly
    context 'integration with AssignmentDateCalculator' do
      let(:original_due_date) { Time.zone.parse('2025-01-15 23:59:00') }
      let(:original_late_due_date) { Time.zone.parse('2025-01-17 23:59:00') }
      let(:requested_due_date) { Time.zone.parse('2025-01-18 23:59:00') }

      let(:assignment_with_late_due_date) do
        Assignment.create!(
          name: 'Assignment with Late Due Date',
          course_to_lms_id: course.course_to_lms(1).id,
          external_assignment_id: 'ext2',
          enabled: true,
          due_date: original_due_date,
          late_due_date: original_late_due_date
        )
      end

      let(:assignment_without_late_due_date) do
        Assignment.create!(
          name: 'Assignment without Late Due Date',
          course_to_lms_id: course.course_to_lms(1).id,
          external_assignment_id: 'ext3',
          enabled: true,
          due_date: original_due_date,
          late_due_date: nil
        )
      end

      let(:request_with_late_due_date) do
        described_class.create!(
          user: user,
          course: course,
          assignment: assignment_with_late_due_date,
          reason: 'Need more time',
          requested_due_date: requested_due_date
        )
      end

      let(:request_without_late_due_date) do
        described_class.create!(
          user: user,
          course: course,
          assignment: assignment_without_late_due_date,
          reason: 'Need more time',
          requested_due_date: requested_due_date
        )
      end

      context 'when assignment has no late due date' do
        it 'returns nil' do
          expect(request_without_late_due_date.calculate_new_late_due_date).to be_nil
        end
      end

      context 'when extend_late_due_date setting is true (default)' do
        before do
          course.course_settings.update!(extend_late_due_date: true)
        end

        it 'shifts the late due date by the same delta as the extension' do
          # Original due date: Jan 15, Late due date: Jan 17 (2 days later)
          # Extension delta: Jan 18 - Jan 15 = 3 days
          # New late due date: Jan 17 + 3 days = Jan 20
          result = request_with_late_due_date.calculate_new_late_due_date
          expected = Time.zone.parse('2025-01-20 23:59:00')
          expect(result).to be_within(1.second).of(expected)
        end
      end

      context 'when extend_late_due_date setting is false' do
        before do
          course.course_settings.update!(extend_late_due_date: false)
        end

        context 'when original late due date is later than extended due date' do
          let(:requested_due_date) { Time.zone.parse('2025-01-16 23:59:00') }

          it 'returns the original late due date' do
            # Extended due date (Jan 16) is before late due date (Jan 17)
            # So return the original late due date
            result = request_with_late_due_date.calculate_new_late_due_date
            expect(result).to eq(original_late_due_date)
          end
        end

        context 'when extended due date is later than original late due date' do
          let(:requested_due_date) { Time.zone.parse('2025-01-20 23:59:00') }

          it 'returns the extended due date' do
            # Extended due date (Jan 20) is after late due date (Jan 17)
            # So return the extended due date
            result = request_with_late_due_date.calculate_new_late_due_date
            expect(result).to eq(requested_due_date)
          end
        end
      end

      context 'when course settings are untouched (extend_late_due_date defaults to true)' do
        it 'shifts the late due date by the extension delta' do
          result = request_with_late_due_date.calculate_new_late_due_date
          expected = Time.zone.parse('2025-01-20 23:59:00')
          expect(result).to be_within(1.second).of(expected)
        end
      end
    end
  end

  describe '#send_email_response' do
    before do
      ENV['DEFAULT_FROM_EMAIL'] = 'flextensions@berkeley.edu'
      course_settings
      allow(EmailService).to receive(:send_email)
    end

    let(:course_settings) do
      course.course_settings.tap do |cs|
        cs.update!(
          enable_emails: true,
          reply_email: 'instructor@example.com',
          email_subject: 'Extension for {{student_name}}',
          email_template: <<~TEMPLATE,
            Dear {{student_name}},
            Your extension request has been {{status}}.
          TEMPLATE
          denial_email_subject: 'Sorry {{student_name}}',
          denial_email_template: 'Your request was {{status}}.'
        )
      end
    end

    it 'sends the approval template with the full variable mapping for an approved request' do
      request.update!(status: 'approved')

      expect(EmailService).to receive(:send_email).with(
        to: user.email,
        cc: nil,
        from: ENV.fetch('DEFAULT_FROM_EMAIL', nil),
        reply_to: course_settings.reply_email,
        subject_template: course_settings.email_subject,
        body_template: course_settings.email_template,
        mapping: {
          'student_name' => user.name,
          'student_email' => user.email,
          'student_id' => 'S12345',
          'assignment_name' => assignment.name,
          'course_name' => course.course_name,
          'course_code' => course.course_code,
          'status' => 'Approved',
          'original_due_date' => assignment.due_date.strftime('%a, %b %-d, %Y %-I:%M %p'),
          'new_due_date' => request.requested_due_date.strftime('%a, %b %-d, %Y %-I:%M %p'),
          'requested_due_date' => request.requested_due_date.strftime('%a, %b %-d, %Y %-I:%M %p'),
          'requested_days' => request.calculate_days_difference.to_s,
          'extension_days' => request.calculate_days_difference.to_s,
          'request_url' => request.request_link,
          'request_details_table' => a_string_including('<strong>Status:</strong>')
        },
        course: course,
        cta_label: 'View Request',
        cta_url: request.request_link,
        deliver_later: false
      )
      request.send_email_response
    end

    it 'sends the denial template for a denied request' do
      request.update!(status: 'denied')

      expect(EmailService).to receive(:send_email).with(
        hash_including(
          subject_template: 'Sorry {{student_name}}',
          body_template: 'Your request was {{status}}.',
          mapping: hash_including('status' => 'Denied')
        )
      )
      request.send_email_response
    end

    it 'uses default from email when reply_email is blank' do
      request.update!(status: 'approved')
      course_settings.update(reply_email: nil)
      expect(EmailService).to receive(:send_email).with(
        hash_including(from: ENV.fetch('DEFAULT_FROM_EMAIL'), reply_to: ENV.fetch('DEFAULT_FROM_EMAIL'))
      )
      request.send_email_response
    end

    it 'does not call EmailService.send_email when emails are disabled' do
      request.update!(status: 'denied')
      course_settings.update(enable_emails: false)
      expect(EmailService).not_to receive(:send_email)
      request.send_email_response
    end
  end

  describe '#email_details_rows' do
    it 'labels the requested date as the new due date once approved' do
      request.update!(status: 'approved')

      rows = request.email_details_rows.to_h
      expect(rows['Status']).to eq('Approved')
      expect(rows['New Due Date']).to eq(request.requested_due_date.strftime('%a, %b %-d, %Y %-I:%M %p'))
      expect(rows['Extension Days']).to eq(request.calculate_days_difference)
      expect(rows).not_to have_key('Requested Due Date')
    end

    it 'shows the requested date and pending status for a pending request' do
      rows = request.email_details_rows.to_h
      expect(rows['Status']).to eq('Pending review')
      expect(rows['Requested Due Date']).to be_present
      expect(rows['Days Requested']).to eq(request.calculate_days_difference)
      expect(rows['Reason']).to eq(request.reason)
    end
  end

  describe 'days in emails after the class deadline moves past the request' do
    before do
      request
      assignment.update!(due_date: 20.days.from_now)
      request.reload
    end

    it 'shows 0 days rather than a negative number' do
      expect(request.email_details_rows.to_h['Days Requested']).to eq(0)
      expect(request.email_template_mapping).to include('requested_days' => '0', 'extension_days' => '0')
    end
  end

  describe '#email_details_html' do
    it 'renders html_safe label/value lines with escaped values' do
      request.update!(reason: 'Sick & <tired>')

      html = request.email_details_html
      expect(html).to be_html_safe
      expect(html).to include("<strong>Status:</strong> Pending review\n")
      expect(html).to include('<strong>Reason:</strong> Sick &amp; &lt;tired&gt;')
      expect(html).not_to include('<table')
    end

    it 'is inserted into templates as markup rather than escaped' do
      rendered = EmailService.render_templates('s', "Details:\n{{request_details_table}}", request.email_template_mapping)
      expect(rendered[:body]).to include('<strong>Status:</strong>')
      expect(rendered[:body]).not_to include('&lt;strong')
    end
  end

  describe '#email_template_mapping' do
    it 'renders {{requested_days}} and its legacy alias {{extension_days}} to the same value' do
      days = request.calculate_days_difference.to_s
      rendered = EmailService.render_templates('{{requested_days}} days', 'Old: {{extension_days}}', request.email_template_mapping)

      expect(rendered[:subject]).to eq("#{days} days")
      expect(rendered[:body]).to eq("Old: #{days}")
    end
  end

  describe 'denial emails from #reject' do
    before do
      ENV['DEFAULT_FROM_EMAIL'] = 'flextensions@berkeley.edu'
      course.course_settings.update!(enable_emails: true, denial_email_subject: 'Denied - {{course_code}}',
                                     denial_email_template: 'Hi {{student_name}}, your request was {{status}}.')
      ActionMailer::Base.deliveries.clear
    end

    it 'emails the student the denial template when staff deny the request' do
      request.reject(instructor)

      mail = ActionMailer::Base.deliveries.last
      expect(mail).to be_present
      expect(mail.to).to eq([ user.email ])
      expect(mail.subject).to eq('Denied - TST101')
      expect(mail.html_part.body.decoded).to include('Hi Student, your request was Denied.')
      expect(mail.text_part.body.decoded).to include('Hi Student, your request was Denied.')
    end

    it 'does not email a student who cancels their own request' do
      request.reject(user)

      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it 'copies the course reply address when staff copies are enabled' do
      course.course_settings.update!(reply_email: 'staff@example.com', cc_course_staff: true)

      request.reject(instructor)

      expect(ActionMailer::Base.deliveries.last.cc).to eq([ 'staff@example.com' ])
    end
  end

  describe '#send_submission_confirmation' do
    before do
      ENV['DEFAULT_FROM_EMAIL'] = 'flextensions@berkeley.edu'
      ActionMailer::Base.deliveries.clear
    end

    it 'emails the student a receipt even when course email notifications are disabled' do
      course.course_settings.update!(enable_emails: false)

      request.send_submission_confirmation

      mail = ActionMailer::Base.deliveries.last
      expect(mail).to be_present
      expect(mail.to).to eq([ user.email ])
      expect(mail.subject).to eq('Extension Request Received: Assignment 1 - TST101')
      expect(mail.html_part.body.decoded).to include('Pending review')
    end

    it 'copies the course reply address when staff copies are enabled' do
      course.course_settings.update!(reply_email: 'staff@example.com', cc_course_staff: true)

      request.send_submission_confirmation

      expect(ActionMailer::Base.deliveries.last.cc).to eq([ 'staff@example.com' ])
    end

    it 'still sends a receipt for an auto-approved request when approval emails are disabled' do
      course.course_settings.update!(enable_emails: false)
      request.update!(status: 'approved', auto_approved: true)

      request.send_submission_confirmation

      expect(ActionMailer::Base.deliveries.last.html_part.body.decoded).to include('approved automatically')
    end

    it 'skips the receipt when the approval email already served as confirmation' do
      course.course_settings.update!(enable_emails: true)
      request.update!(status: 'approved', auto_approved: true)

      request.send_submission_confirmation

      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it 'logs a delivery failure instead of raising' do
      allow(RequestMailer).to receive(:submission_confirmation).and_raise(StandardError, 'smtp down')
      allow(Rails.error).to receive(:report)

      expect { request.send_submission_confirmation }.not_to raise_error
      expect(Rails.error).to have_received(:report).with(an_instance_of(StandardError), hash_including(handled: true))
    end
  end

  describe "with the student's own deadline" do
    let(:link) { CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123') }
    let(:main_due_date) { Time.zone.parse('2027-01-29 23:59') }
    let(:section_due_date) { main_due_date + 2.days }
    let(:pensive_assignment) do
      Assignment.create!(name: 'HW', course_to_lms: link, external_assignment_id: 'hw1', enabled: true,
                         due_date: main_due_date, late_due_date: main_due_date + 5.days)
    end
    let(:pensive_request) do
      described_class.create!(user: user, course: course, assignment: pensive_assignment, reason: 'r',
                              requested_due_date: main_due_date + 3.days)
    end

    def stub_deadline(due_date, late_due_date = pensive_assignment.late_due_date)
      allow(StudentDeadline).to receive(:for).and_return(StudentDeadline.new(due_date: due_date, late_due_date: late_due_date))
    end

    it 'counts days and the late deadline from it' do
      stub_deadline(section_due_date, main_due_date + 4.days)
      pensive_request.refresh_student_deadline
      pensive_request.save!

      expect(pensive_request.extension_days).to eq(1)
      expect(pensive_request.calculate_new_late_due_date).to eq(main_due_date + 5.days)
      expect(pensive_request.email_template_mapping['original_due_date']).to include('Jan 31')
      pensive_request.update!(status: 'approved')
      expect(described_class.total_approved_late_days_by_user(course)[user.id]).to eq(1)
    end

    it 'stores nothing when it matches, so the request follows the assignment' do
      stub_deadline(main_due_date)
      pensive_request.refresh_student_deadline
      pensive_request.save!
      expect(pensive_request).to have_attributes(student_due_date: nil, student_late_due_date: nil)

      pensive_assignment.update!(due_date: main_due_date + 1.day)
      expect(pensive_request.reload.original_due_date).to eq(main_due_date + 1.day)
    end

    it 'does not look anything up for other LMSs' do
      expect(StudentDeadline).not_to receive(:for)
      request.refresh_student_deadline
      expect(request.student_due_date).to be_nil
    end

    it 'checks again when staff approve, and refuses a date that is no longer later' do
      stub_deadline(main_due_date + 4.days)
      expect_any_instance_of(PensiveFacade).not_to receive(:provision_extension) # rubocop:disable RSpec/AnyInstance

      expect(pensive_request.approve_by(instructor)).to be(false)
      expect(pensive_request.errors.full_messages.to_sentence).to include("student's current due date (Tue, Feb 2")
      expect(pensive_request.reload).to have_attributes(status: 'pending', student_due_date: main_due_date + 4.days)
    end
  end

  describe '.total_approved_late_days_by_user' do
    let(:assignment2) do
      Assignment.create!(
        name: 'Assignment 2',
        course_to_lms_id: course.course_to_lms(1).id,
        external_assignment_id: 'ext2',
        enabled: true,
        due_date: 5.days.from_now
      )
    end

    it 'sums approved days across different assignments' do
      described_class.create!(user: user, course: course, assignment: assignment,
                              reason: 'r', status: 'approved',
                              requested_due_date: assignment.due_date + 2.days)
      described_class.create!(user: user, course: course, assignment: assignment2,
                              reason: 'r', status: 'approved',
                              requested_due_date: assignment2.due_date + 3.days)

      result = described_class.total_approved_late_days_by_user(course)
      expect(result[user.id]).to eq(5)
    end

    it 'takes the wider window when multiple requests exist for the same assignment' do
      described_class.create!(user: user, course: course, assignment: assignment,
                              reason: 'r', status: 'approved',
                              requested_due_date: assignment.due_date + 2.days)
      described_class.create!(user: user, course: course, assignment: assignment,
                              reason: 'r', status: 'approved',
                              requested_due_date: assignment.due_date + 5.days)

      result = described_class.total_approved_late_days_by_user(course)
      expect(result[user.id]).to eq(5)
    end

    it 'does not count denied requests' do
      described_class.create!(user: user, course: course, assignment: assignment,
                              reason: 'r', status: 'denied',
                              requested_due_date: assignment.due_date + 3.days)

      result = described_class.total_approved_late_days_by_user(course)
      expect(result[user.id]).to eq(0)
    end

    it 'does not count pending requests' do
      described_class.create!(user: user, course: course, assignment: assignment,
                              reason: 'r', status: 'pending',
                              requested_due_date: assignment.due_date + 3.days)

      result = described_class.total_approved_late_days_by_user(course)
      expect(result[user.id]).to eq(0)
    end

    it 'returns 0 for users with no approved requests' do
      result = described_class.total_approved_late_days_by_user(course)
      expect(result[user.id]).to eq(0)
    end
  end

  describe '#request_link', app_origin: 'https://flextensions.example.com' do
    it 'is an absolute URL to the request, for email and Slack notifications' do
      expect(request.request_link)
        .to eq("https://flextensions.example.com/courses/#{course.id}/requests/#{request.id}")
    end
  end
end

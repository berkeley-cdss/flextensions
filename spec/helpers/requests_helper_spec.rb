require 'rails_helper'

RSpec.describe RequestsHelper, type: :helper do
  describe '#mass_action_message' do
    it 'reports a full success' do
      expect(helper.mass_action_message('approved', processed_count: 1, failed_count: 0))
        .to eq('1 request approved successfully.')
      expect(helper.mass_action_message('denied', processed_count: 3, failed_count: 0))
        .to eq('3 requests denied successfully.')
    end

    it 'reports failures without a note when none are stale' do
      expect(helper.mass_action_message('approved', processed_count: 2, failed_count: 1, stale_count: 0))
        .to eq('2 requests approved. 1 failed.')
    end

    it 'explains stale failures' do
      expect(helper.mass_action_message('approved', processed_count: 0, failed_count: 2, stale_count: 1))
        .to eq("0 requests approved. 2 failed. 1 request can't be approved because the requested date " \
               'is not later than the current due date.')
      expect(helper.mass_action_message('approved', processed_count: 0, failed_count: 2, stale_count: 2))
        .to include("2 requests can't be approved")
    end
  end

  describe 'deadline moved messages' do
    let(:lms_name) { 'Canvas' }
    let(:lms) { instance_double(Lms, lms_name: lms_name) }
    let(:assignment) { instance_double(Assignment, course_to_lms: instance_double(CourseToLms, lms: lms)) }
    let(:status) { 'pending' }
    let(:extends) { false }
    let(:request) { instance_double(Request, status: status, assignment: assignment, extends_current_deadline?: extends) }

    context 'when the request still extends the deadline' do
      let(:extends) { true }

      it 'shows nothing' do
        expect(helper.deadline_moved_staff_message(request)).to be_nil
        expect(helper.deadline_moved_student_message(request)).to be_nil
      end
    end

    context 'when the request was denied' do
      let(:status) { 'denied' }

      it 'shows nothing' do
        expect(helper.deadline_moved_staff_message(request)).to be_nil
        expect(helper.deadline_moved_student_message(request)).to be_nil
      end
    end

    context 'when the request is pending' do
      it 'tells staff to edit or deny it' do
        expect(helper.deadline_moved_staff_message(request))
          .to include("can't be approved", 'or deny it.')
      end

      it 'tells the student to edit it' do
        message = helper.deadline_moved_student_message(request)
        expect(message).to include("can't be approved", 'Edit it to choose a later date.')
        expect(message).not_to include('deny')
      end
    end

    context 'when the request was approved' do
      let(:status) { 'approved' }

      it 'names the LMS for staff instead of saying "LMS"' do
        message = helper.deadline_moved_staff_message(request)
        expect(message).to include('Canvas may still be using', "student's date in Canvas")
        expect(message).not_to include('LMS')
      end

      it 'names the LMS for the student' do
        expect(helper.deadline_moved_student_message(request))
          .to include('Canvas may still be using this earlier date for you', 'contact your course staff')
      end

      context 'with a Gradescope assignment' do
        let(:lms_name) { 'Gradescope' }

        it 'names Gradescope' do
          expect(helper.deadline_moved_staff_message(request)).to include('Gradescope may still be using')
        end
      end
    end
  end
end

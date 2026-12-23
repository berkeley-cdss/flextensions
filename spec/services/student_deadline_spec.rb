require 'rails_helper'

RSpec.describe StudentDeadline do
  let(:course) { create(:course) }
  let(:student) { create(:user, email: 'student@example.com') }
  let(:link) { CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123') }
  let(:due_date) { Time.zone.parse('2027-01-29 23:59') }
  let(:assignment) do
    Assignment.create!(name: 'HW', course_to_lms: link, external_assignment_id: 'hw1', lms_url: 'https://pensive.com/hw1',
                       due_date: due_date, late_due_date: due_date + 2.days)
  end
  let(:facade) { instance_double(PensiveFacade) }

  before { allow(PensiveFacade).to receive(:from_user).and_return(facade) }

  def pensive_reports(due_time, late_due_time: nil, extension: nil)
    allow(facade).to receive(:student_deadline).with('https://pensive.com/hw1', 'student@example.com').and_return(
      Lmss::Pensive::Override.new('due_time' => due_time, 'late_due_time' => late_due_time, 'extension' => extension)
    )
  end

  def past_request(**attributes)
    Request.create!(user: student, course: course, assignment: assignment, reason: 'r', status: 'approved',
                    requested_due_date: due_date + 5.days, **attributes)
  end

  def deadline = described_class.for(assignment, student)

  it "uses the student's current deadline when they have no extension" do
    pensive_reports('2027-02-01T07:59:00Z', late_due_time: '2027-02-03T07:59:00Z')

    expect(deadline).to have_attributes(due_date: Time.utc(2027, 2, 1, 7, 59), late_due_date: Time.utc(2027, 2, 3, 7, 59))
  end

  context 'when the student already has an extension' do
    before { pensive_reports('2027-02-10T07:59:00Z', extension: { 'extension_id' => 'x' }) }

    it 'never counts from the extended deadline' do
      expect(deadline).to have_attributes(due_date: due_date, late_due_date: due_date + 2.days)
    end

    it 'reuses the deadline known at their last request' do
      past_request(student_due_date: due_date + 1.day)

      expect(deadline).to have_attributes(due_date: due_date + 1.day, late_due_date: due_date + 2.days)
    end
  end

  it "falls back to the assignment's deadline when the lookup fails" do
    allow(facade).to receive(:student_deadline).and_raise(Lmss::Pensive::RequestError, 'down')

    expect(deadline.due_date).to eq(due_date)
  end

  it 'does not ask other LMSs' do
    canvas_assignment = create(:assignment, course_to_lms: course.course_to_lms(1))

    expect(described_class.for(canvas_assignment, student).due_date).to eq(canvas_assignment.due_date)
  end
end

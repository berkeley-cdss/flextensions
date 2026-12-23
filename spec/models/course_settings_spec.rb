# == Schema Information
#
# Table name: course_settings
#
#  id                                 :bigint           not null, primary key
#  auto_approve_days                  :integer          default(0)
#  auto_approve_extended_request_days :integer          default(0)
#  email_subject                      :string
#  email_template                     :text
#  enable_emails                      :boolean          default(FALSE)
#  enable_extensions                  :boolean          default(FALSE)
#  enable_gradescope                  :boolean          default(FALSE)
#  enable_min_hours_before_deadline   :boolean          default(TRUE), not null
#  enable_pensive                     :boolean          default(FALSE), not null
#  enable_slack_webhook_url           :boolean
#  extend_late_due_date               :boolean          default(TRUE), not null
#  gradescope_course_url              :string
#  max_auto_approve                   :integer          default(0)
#  min_hours_before_deadline          :integer          default(0), not null
#  pending_notification_email         :string
#  pending_notification_frequency     :string
#  pensive_course_url                 :string
#  reply_email                        :string
#  slack_webhook_url                  :string
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  course_id                          :bigint           not null
#
# Indexes
#
#  index_course_settings_on_course_id  (course_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (course_id => courses.id)
#
require 'rails_helper'

RSpec.describe CourseSettings, type: :model do
  let(:course) { create(:course, canvas_id: 'canvas_123', course_name: 'Test Course', course_code: 'TEST101') }
  let(:course_settings) { course.course_settings }

  describe 'associations' do
    it 'belongs to course' do
      expect(course_settings.course).to eq(course)
    end

    it 'does not allow a second settings record for the same course' do
      duplicate = described_class.new(course: course)
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:course_id]).to include('has already been taken')
    end
  end

  describe 'minimum hours before deadline defaults' do
    it 'defaults to enabled with zero hours' do
      expect(course_settings.enable_min_hours_before_deadline).to be true
      expect(course_settings.min_hours_before_deadline).to eq(0)
    end
  end

  describe 'default email templates' do
    it 'leaves every subject and body NULL so the default is not stored' do
      expect(course_settings.email_subject).to be_nil
      expect(course_settings.email_template).to be_nil
      expect(course_settings.denial_email_subject).to be_nil
      expect(course_settings.denial_email_template).to be_nil
    end

    it 'uses {{requested_days}} rather than the old {{extension_days}} name in the defaults' do
      expect(described_class::DEFAULT_APPROVAL_EMAIL_TEMPLATE).to include('{{requested_days}}')
      expect(described_class::DEFAULT_DENIAL_EMAIL_TEMPLATE).to include('{{requested_days}}')
      expect(described_class::DEFAULT_APPROVAL_EMAIL_TEMPLATE).not_to include('{{extension_days}}')
      expect(described_class::DEFAULT_DENIAL_EMAIL_TEMPLATE).not_to include('{{extension_days}}')
    end

    it 'keeps explicitly provided values' do
      other = create(:course)
      other.course_settings.update!(email_subject: 'Custom', email_template: 'Custom body',
                                    denial_email_subject: 'Denied', denial_email_template: 'Denied body')

      expect(other.course_settings.reload.email_subject).to eq('Custom')
      expect(other.course_settings.reload.email_template).to eq('Custom body')
      expect(other.course_settings.reload.denial_email_subject).to eq('Denied')
      expect(other.course_settings.reload.denial_email_template).to eq('Denied body')
    end

    it 'stores NULL when the approval template is saved blank or equal to the default' do
      course_settings.update!(email_subject: 'Custom', email_template: 'Custom body')
      course_settings.update!(email_subject: '', email_template: described_class::DEFAULT_APPROVAL_EMAIL_TEMPLATE)

      expect(course_settings.reload.email_subject).to be_nil
      expect(course_settings.reload.email_template).to be_nil
      expect(course_settings.email_templates_for('approved')).to eq(
        subject: described_class::DEFAULT_APPROVAL_EMAIL_SUBJECT, body: described_class::DEFAULT_APPROVAL_EMAIL_TEMPLATE
      )
    end

    it 'stores NULL when the denial template is saved blank or equal to the default' do
      course_settings.update!(denial_email_subject: 'Custom', denial_email_template: 'Custom body')
      course_settings.update!(denial_email_subject: '   ',
                              denial_email_template: described_class::DEFAULT_DENIAL_EMAIL_TEMPLATE)

      expect(course_settings.reload.denial_email_subject).to be_nil
      expect(course_settings.reload.denial_email_template).to be_nil
    end

    it 'treats the default submitted with CRLF line endings from the form as not customized' do
      course_settings.update!(email_template: described_class::DEFAULT_APPROVAL_EMAIL_TEMPLATE.gsub("\n", "\r\n"),
                              denial_email_template: described_class::DEFAULT_DENIAL_EMAIL_TEMPLATE.gsub("\n", "\r\n"))

      expect(course_settings.reload.email_template).to be_nil
      expect(course_settings.reload.denial_email_template).to be_nil
    end

    it 'normalizes CRLF line endings in customized templates' do
      course_settings.update!(email_template: "Line one\r\nLine two", denial_email_template: "Sorry\r\nNo")

      expect(course_settings.reload.email_template).to eq("Line one\nLine two")
      expect(course_settings.reload.denial_email_template).to eq("Sorry\nNo")
    end
  end

  describe 'staff copies of student notifications' do
    it 'is off by default with no CC address' do
      expect(course_settings.cc_course_staff).to be false
      expect(course_settings.staff_cc_email).to be_nil
    end

    it 'requires a reply email when enabled' do
      course_settings.reply_email = nil
      course_settings.cc_course_staff = true

      expect(course_settings).not_to be_valid
      expect(course_settings.errors[:cc_course_staff]).to include('requires a Course Reply Email Address to send copies to')
    end

    it 'uses the reply email as the CC address when enabled' do
      course_settings.update!(reply_email: 'staff@example.com', cc_course_staff: true)

      expect(course_settings.staff_cc_email).to eq('staff@example.com')
    end
  end

  describe '#email_templates_for' do
    it 'returns the approval subject and body for an approved request' do
      course_settings.update!(email_subject: 'Yay {{student_name}}', email_template: 'Approved body')

      expect(course_settings.email_templates_for('approved')).to eq(subject: 'Yay {{student_name}}', body: 'Approved body')
    end

    it 'returns the denial subject and body for a denied request' do
      course_settings.update!(denial_email_subject: 'Sorry', denial_email_template: 'Denied body')

      expect(course_settings.email_templates_for(:denied)).to eq(subject: 'Sorry', body: 'Denied body')
    end

    it 'falls back to the defaults when the denial template is not customized' do
      expect(course_settings.email_templates_for('denied')).to eq(
        subject: described_class::DEFAULT_DENIAL_EMAIL_SUBJECT,
        body: described_class::DEFAULT_DENIAL_EMAIL_TEMPLATE
      )
    end

    it 'raises for a status that has no template' do
      expect { course_settings.email_templates_for('pending') }.to raise_error(ArgumentError, /pending/)
    end
  end

  describe 'validations' do
    context 'when enable_gradescope is true' do
      it 'validates gradescope_course_url format' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/123456'
        expect(course_settings).to be_valid
      end

      it 'rejects invalid gradescope_course_url' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://example.com/invalid'
        expect(course_settings).not_to be_valid
        expect(course_settings.errors[:gradescope_course_url]).to include('must be a valid Gradescope course URL like https://gradescope.com/courses/123456')
      end

      it 'rejects a blank gradescope_course_url' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = nil
        expect(course_settings).not_to be_valid
        expect(course_settings.errors[:gradescope_course_url]).to include('must be a valid Gradescope course URL like https://gradescope.com/courses/123456')
      end

      it 'accepts gradescope.com without www' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://gradescope.com/courses/789012'
        expect(course_settings).to be_valid
      end

      it 'accepts gradescope_course_url with trailing slash' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/123456/'
        expect(course_settings).to be_valid
      end

      it 'rejects gradescope_course_url without course ID' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/'
        expect(course_settings).not_to be_valid
      end

      it 'rejects gradescope_course_url with non-numeric course ID' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/abc'
        expect(course_settings).not_to be_valid
      end
    end

    context 'when enable_gradescope is false' do
      it 'does not validate gradescope_course_url' do
        course_settings.enable_gradescope = false
        course_settings.gradescope_course_url = 'invalid_url'
        expect(course_settings).to be_valid
      end
    end
  end

  describe 'linking a Pensive class' do
    def link_with(url)
      course_settings.update(enable_pensive: true, pensive_course_url: url)
    end

    it 'takes the class id from the URL of any page in the class' do
      [
        'https://pensive.com/teacher/classes/abc123',
        'https://www.pensive.com/teacher/classes/abc123/',
        'https://pensive.com/teacher/classes/abc123/my-assignments/exams/mt1?tab=grades'
      ].each do |url|
        expect(link_with(url)).to be(true), url
        expect(course.pensive_id).to eq('abc123')
      end
      expect(CourseToLms.where(course: course, lms_id: PENSIVE_LMS_ID).count).to eq(1)
    end

    it 'rejects URLs without a Pensive class' do
      [ nil, '', 'https://pensive.com/teacher/classes/', 'https://example.com/teacher/classes/abc123',
        "https://pensive.com/teacher/classes/abc123\njavascript:alert(1)" ].each do |url|
        expect(link_with(url)).to be(false), url.inspect
        expect(course_settings.errors[:pensive_course_url]).to be_present
      end
    end

    it 'does nothing while Pensive is off' do
      course_settings # Creating the course also links it to Canvas.

      expect { course_settings.update!(enable_pensive: false, pensive_course_url: 'nonsense') }
        .not_to change(CourseToLms, :count)
    end
  end

  describe '#create_or_update_gradescope_link' do
    context 'when enable_gradescope is true' do
      before do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/123456'
      end

      it 'creates a CourseToLms record for Gradescope' do
        expect do
          course_settings.save!
        end.to change(CourseToLms, :count).by(1)

        course_to_lms = CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)
        expect(course_to_lms).to be_present
        expect(course_to_lms.external_course_id).to eq('123456')
      end

      it 'updates existing CourseToLms record if it already exists' do
        CourseToLms.create!(course_id: course.id, lms_id: GRADESCOPE_LMS_ID, external_course_id: '999999')

        expect do
          course_settings.save!
        end.not_to change(CourseToLms, :count)

        course_to_lms = CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)
        expect(course_to_lms.external_course_id).to eq('123456')
      end

      it 'extracts course ID from URL without www' do
        course_settings.gradescope_course_url = 'https://gradescope.com/courses/789012'
        course_settings.save!

        course_to_lms = CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)
        expect(course_to_lms.external_course_id).to eq('789012')
      end

      it 'extracts course ID from URL with trailing slash' do
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/456789/'
        course_settings.save!

        course_to_lms = CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)
        expect(course_to_lms.external_course_id).to eq('456789')
      end
    end

    context 'when enable_gradescope is false' do
      before do
        course_settings.enable_gradescope = false
      end

      it 'does not create a CourseToLms record' do
        expect do
          course_settings.save!
        end.not_to change(CourseToLms, :count)
      end
    end

    context 'when toggling enable_gradescope from true to false' do
      it 'does not delete existing CourseToLms record' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/123456'
        course_settings.save!

        expect(CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)).to be_present

        course_settings.enable_gradescope = false
        course_settings.save!

        # CourseToLms should still exist (TODO: this might be expected behavior to clean up)
        expect(CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)).to be_present
      end
    end

    context 'when updating gradescope_course_url while enabled' do
      it 'updates the external_course_id' do
        course_settings.enable_gradescope = true
        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/123456'
        course_settings.save!

        course_settings.gradescope_course_url = 'https://www.gradescope.com/courses/999999'
        course_settings.save!

        course_to_lms = CourseToLms.find_by(course_id: course.id, lms_id: GRADESCOPE_LMS_ID)
        expect(course_to_lms.external_course_id).to eq('999999')
      end
    end
  end

  describe 'pending notification validations' do
    context 'pending_notification_frequency' do
      it 'accepts nil' do
        course_settings.pending_notification_frequency = nil
        expect(course_settings).to be_valid
      end

      it 'accepts "hourly"' do
        course_settings.pending_notification_frequency = 'hourly'
        course_settings.pending_notification_email = 'test@example.com'
        expect(course_settings).to be_valid
      end

      it 'accepts "daily"' do
        course_settings.pending_notification_frequency = 'daily'
        course_settings.pending_notification_email = 'test@example.com'
        expect(course_settings).to be_valid
      end

      it 'accepts "weekly"' do
        course_settings.pending_notification_frequency = 'weekly'
        course_settings.pending_notification_email = 'test@example.com'
        expect(course_settings).to be_valid
      end

      it 'rejects "monthly"' do
        course_settings.pending_notification_frequency = 'monthly'
        course_settings.pending_notification_email = 'test@example.com'
        expect(course_settings).not_to be_valid
        expect(course_settings.errors[:pending_notification_frequency]).to be_present
      end
    end

    context 'pending_notification_email' do
      it 'is required when frequency is set' do
        course_settings.pending_notification_frequency = 'daily'
        course_settings.pending_notification_email = nil
        expect(course_settings).not_to be_valid
        expect(course_settings.errors[:pending_notification_email]).to be_present
      end

      it 'validates email format when frequency is set' do
        course_settings.pending_notification_frequency = 'daily'
        course_settings.pending_notification_email = 'not-an-email'
        expect(course_settings).not_to be_valid
        expect(course_settings.errors[:pending_notification_email]).to be_present
      end

      it 'accepts a valid email when frequency is set' do
        course_settings.pending_notification_frequency = 'daily'
        course_settings.pending_notification_email = 'instructor@berkeley.edu'
        expect(course_settings).to be_valid
      end

      it 'is not required when frequency is nil' do
        course_settings.pending_notification_frequency = nil
        course_settings.pending_notification_email = nil
        expect(course_settings).to be_valid
      end
    end

    context 'normalization' do
      it 'normalizes empty string frequency to nil' do
        course_settings.pending_notification_frequency = ''
        course_settings.valid?
        expect(course_settings.pending_notification_frequency).to be_nil
      end

      it 'normalizes empty string email to nil' do
        course_settings.pending_notification_email = ''
        course_settings.valid?
        expect(course_settings.pending_notification_email).to be_nil
      end

      it 'clears email when frequency is set to nil on save' do
        course_settings.pending_notification_frequency = 'daily'
        course_settings.pending_notification_email = 'test@example.com'
        course_settings.save!

        course_settings.pending_notification_frequency = nil
        course_settings.save!
        course_settings.reload

        expect(course_settings.pending_notification_email).to be_nil
      end
    end
  end

  describe '.with_pending_notifications' do
    it 'returns records matching the given frequency with an email set' do
      course_settings.update!(pending_notification_frequency: 'daily', pending_notification_email: 'a@example.com')

      other_course = create(:course, canvas_id: 'other_123', course_name: 'Other', course_code: 'OTHER101')
      other_course.course_settings.update!(pending_notification_frequency: 'weekly', pending_notification_email: 'b@example.com')

      results = described_class.with_pending_notifications('daily')
      expect(results).to include(course_settings)
      expect(results).not_to include(other_course.course_settings)
    end

    it 'excludes records with nil email' do
      course_settings.update_columns(pending_notification_frequency: 'daily', pending_notification_email: nil) # rubocop:disable Rails/SkipsModelValidations

      results = described_class.with_pending_notifications('daily')
      expect(results).not_to include(course_settings)
    end
  end

  describe '#extract_gradescope_course_id' do
    it 'extracts course ID from valid URL' do
      url = 'https://www.gradescope.com/courses/123456'
      expect(course_settings.extract_gradescope_course_id(url)).to eq('123456')
    end

    it 'extracts course ID from URL without www' do
      url = 'https://gradescope.com/courses/789012'
      expect(course_settings.extract_gradescope_course_id(url)).to eq('789012')
    end

    it 'extracts course ID from URL with trailing slash' do
      url = 'https://www.gradescope.com/courses/456789/'
      expect(course_settings.extract_gradescope_course_id(url)).to eq('456789')
    end
  end

  describe 'extend_late_due_date setting' do
    it 'defaults to true for new course settings' do
      new_course = create(:course, canvas_id: 'canvas_new', course_name: 'New Course', course_code: 'NEW101')
      expect(new_course.course_settings.extend_late_due_date).to be true
    end

    it 'can be set to false' do
      course_settings.extend_late_due_date = false
      course_settings.save!
      expect(course_settings.reload.extend_late_due_date).to be false
    end

    it 'can be toggled from true to false' do
      course_settings.extend_late_due_date = true
      course_settings.save!
      expect(course_settings.extend_late_due_date).to be true

      course_settings.extend_late_due_date = false
      course_settings.save!
      expect(course_settings.reload.extend_late_due_date).to be false
    end

    it 'can be toggled from false to true' do
      course_settings.extend_late_due_date = false
      course_settings.save!
      expect(course_settings.extend_late_due_date).to be false

      course_settings.extend_late_due_date = true
      course_settings.save!
      expect(course_settings.reload.extend_late_due_date).to be true
    end
  end
end

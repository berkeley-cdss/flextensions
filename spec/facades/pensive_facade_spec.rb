require 'rails_helper'
require 'webmock/rspec'

RSpec.describe PensiveFacade do
  let(:facade) { described_class.from_user(nil) }
  let(:api) { 'https://api.pensive.com/api/b2s/v1/external-client' }
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:hw_url) { 'https://pensive.com/teacher/classes/abc123/my-assignments/online/hw1' }

  before do
    stub_const('ENV', ENV.to_h.merge('PENSIVE_EMAIL' => 'pensive-bot@example.com', 'PENSIVE_API_KEY' => 'secret-key'))
  end

  describe '.configured?' do
    it 'needs both the account and its key' do
      expect(described_class).to be_configured

      %w[PENSIVE_EMAIL PENSIVE_API_KEY].each do |name|
        stub_const('ENV', ENV.to_h.merge(name => ''))
        expect(described_class).not_to be_configured
      end
    end
  end

  describe '#get_all_assignments' do
    def stub_list(**response)
      stub_request(:get, "#{api}/assignments").with(query: { clazz_id: 'abc123' }).to_return(headers: json, **response)
    end

    it 'maps the assignments, authenticating with the bot key' do
      stub = stub_request(:get, "#{api}/assignments")
             .with(query: { clazz_id: 'abc123' }, headers: { 'Authorization' => 'Bearer secret-key' })
             .to_return(headers: json, body: {
               clazz_id: 'abc123', timezone: 'America/Los_Angeles', sections: [],
               assignments: [ { assignment_id: 'hw1', name: 'Homework 1', format: 'online', assignment_url: hw_url,
                                release_time: nil, due_time: '2027-01-30T07:59:00Z', late_due_time: '2027-02-01T07:59:00Z',
                                section_timings: [] } ]
             }.to_json)

      assignment = facade.get_all_assignments('abc123').sole

      expect(stub).to have_been_requested
      expect(assignment).to have_attributes(id: 'hw1', name: 'Homework 1', url: hw_url, release_date: nil,
                                            due_date: '2027-01-30T07:59:00Z', late_due_date: '2027-02-01T07:59:00Z')
    end

    it 'tells staff to add the bot account when it has no access to the class' do
      stub_list(status: 403, body: { detail: 'Forbidden' }.to_json)

      expect { facade.get_all_assignments('abc123') }
        .to raise_error(Lmss::Pensive::AuthenticationError, /add pensive-bot@example.com as an instructor/)
    end

    it 'does not blame the course when the key itself is rejected' do
      stub_list(status: 401, body: { detail: 'Not authenticated' }.to_json)

      expect { facade.get_all_assignments('abc123') }
        .to raise_error(Lmss::Pensive::AuthenticationError, /rejected the Flextensions API key/)
    end

    it 'raises instead of reporting an empty class when the response is malformed' do
      stub_list(status: 200, body: { oops: true }.to_json)

      expect { facade.get_all_assignments('abc123') }.to raise_error(Lmss::Pensive::RequestError)
    end

    it 'copes with an error page that is not JSON' do
      stub_list(status: 502, body: '<html>Bad gateway</html>')

      expect { facade.get_all_assignments('abc123') }.to raise_error(Lmss::Pensive::RequestError, /HTTP 502/)
    end

    it 'raises when Pensive cannot be reached' do
      stub_request(:get, "#{api}/assignments").with(query: { clazz_id: 'abc123' }).to_timeout

      expect { facade.get_all_assignments('abc123') }.to raise_error(Lmss::Pensive::RequestError, /Could not reach Pensive/)
    end

    it 'raises without making a request when no key is configured' do
      stub_const('ENV', ENV.to_h.merge('PENSIVE_API_KEY' => ''))

      expect { facade.get_all_assignments('abc123') }.to raise_error(Lmss::Pensive::AuthenticationError, /not set up/)
    end
  end

  describe '#provision_extension' do
    let(:course) { create(:course) }
    let(:link) { CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123') }
    let(:due_date) { Time.zone.parse('2027-01-29 23:59') }
    let(:grant_url) { "#{api}/grant-extension" }
    let(:granted) { { status: 200, headers: json, body: { success: true, message: 'ok' }.to_json } }

    before do
      Assignment.create!(name: 'Homework 1', course_to_lms: link, external_assignment_id: 'hw1', lms_url: hw_url, due_date: due_date)
    end

    def provision(new_due_date)
      facade.provision_extension('abc123', 'student@example.com', 'hw1', new_due_date.iso8601)
    end

    it 'sends the stored URL, email and number of days' do
      stub = stub_request(:post, grant_url)
             .with(body: { assignment_url: hw_url, student_email: 'student@example.com', num_days: 2 }.to_json)
             .to_return(granted)

      expect(provision(due_date + 2.days)).to have_attributes(id: nil, student_id: 'student@example.com', num_days: 2)
      expect(stub).to have_been_requested.once
    end

    it 'resends once after a conflict' do
      stub = stub_request(:post, grant_url).to_return({ status: 409, headers: json, body: '{}' }, granted)

      provision(due_date + 1.day)

      expect(stub).to have_been_requested.twice
    end

    it "passes on Pensive's reason for refusing" do
      stub_request(:post, grant_url).to_return(status: 404, headers: json, body: { detail: 'Student not found' }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /Student not found/)
    end

    it 'reads the messages out of a validation error' do
      stub_request(:post, grant_url)
        .to_return(status: 422, headers: json, body: { detail: [ { msg: 'Field required' } ] }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /Field required/)
    end

    it 'does not treat an unconfirmed response as success' do
      stub_request(:post, grant_url).to_return(status: 200, headers: json, body: { success: false }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /did not confirm/)
    end

    it 'refuses more days than Pensive allows without calling it' do
      expect { provision(due_date + 366.days) }.to raise_error(PensiveFacade::PensiveAPIError, /between 1 and 365/)
    end

    it 'refuses an assignment that was never synced' do
      expect { facade.provision_extension('abc123', 'student@example.com', 'other', due_date.iso8601) }
        .to raise_error(PensiveFacade::PensiveAPIError, /Sync assignments/)
    end
  end

  describe '.days_to_reach' do
    def days(from, to)
      described_class.days_to_reach(Time.zone.parse(from), Time.zone.parse(to))
    end

    it 'counts whole days when the time of day is unchanged or earlier' do
      expect(days('2027-01-29 23:59', '2027-01-31 23:59')).to eq(2)
      expect(days('2027-01-29 23:59', '2027-01-31 17:00')).to eq(2)
    end

    it 'rounds up when the new time is later in the day' do
      expect(days('2027-01-29 10:00', '2027-01-31 23:59')).to eq(3)
      expect(days('2027-01-29 10:00', '2027-01-29 23:59')).to eq(1)
    end

    it 'is not thrown off by daylight saving changes' do
      expect(days('2027-03-13 23:59', '2027-03-14 23:59')).to eq(1)
      expect(days('2027-11-06 23:59', '2027-11-07 23:59')).to eq(1)
    end
  end
end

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

  describe '#student_deadline' do
    def lookup = facade.student_deadline(hw_url, 'student@example.com')

    def stub_students(students)
      stub_request(:get, "#{api}/extensions").with(query: { assignment_url: hw_url, student_email: 'student@example.com' })
                                             .to_return(status: 200, headers: json, body: { assignment_id: 'hw1', students: students }.to_json)
    end

    it 'returns the deadline that applies now, with no id when there is no extension' do
      stub_students([ { student_email: 'student@example.com', due_time: '2027-02-01T07:59:00Z', late_due_time: nil, extension: nil } ])

      expect(lookup).to have_attributes(id: nil, override_due_date: '2027-02-01T07:59:00Z', override_late_due_date: nil)
    end

    it 'raises when Pensive returns no student' do
      stub_students([])

      expect { lookup }.to raise_error(Lmss::Pensive::RequestError, /did not return/)
    end
  end

  describe '#provision_extension' do
    let(:course) { create(:course) }
    let(:link) { CourseToLms.create!(course: course, lms: Lms.PENSIVE_LMS, external_course_id: 'abc123') }
    let(:due_date) { Time.zone.parse('2027-01-29 23:59') }
    let(:late_due_date) { due_date + 2.days }
    let(:extensions_url) { "#{api}/extensions" }
    let(:granted) do
      { status: 200, headers: json, body: { student: {
        student_email: 'student@example.com', due_time: '2027-02-01T01:00:00Z', late_due_time: '2027-02-03T01:00:00Z',
        extension: { extension_id: 'hw1:s1', due_time: '2027-02-01T01:00:00Z', late_due_time: '2027-02-03T01:00:00Z' }
      } }.to_json }
    end

    before do
      Assignment.create!(name: 'Homework 1', course_to_lms: link, external_assignment_id: 'hw1', lms_url: hw_url,
                         due_date: due_date, late_due_date: late_due_date)
    end

    def provision(new_due_date, new_late_due_date = nil)
      facade.provision_extension('abc123', 'student@example.com', 'hw1', new_due_date.iso8601, new_late_due_date&.iso8601)
    end

    def stub_put(**times)
      stub_request(:put, extensions_url)
        .with(body: { assignment_url: hw_url, student_email: 'student@example.com', **times }.to_json)
        .to_return(granted)
    end

    it 'sends the exact times and returns what Pensive set' do
      stub = stub_put(due_time: '2027-01-31T17:00:00-08:00', late_due_time: '2027-02-02T17:00:00-08:00')

      override = provision(Time.zone.parse('2027-01-31 17:00'), Time.zone.parse('2027-02-02 17:00'))

      expect(stub).to have_been_requested.once
      expect(override).to have_attributes(id: 'hw1:s1', student_id: 'student@example.com',
                                          override_due_date: '2027-02-01T01:00:00Z',
                                          override_late_due_date: '2027-02-03T01:00:00Z')
    end

    it 'leaves out the late deadline when there is none to set' do
      stub = stub_put(due_time: (due_date + 1.day).iso8601)

      provision(due_date + 1.day)

      expect(stub).to have_been_requested.once
    end

    it 'resends once after a conflict' do
      stub = stub_request(:put, extensions_url).to_return({ status: 409, headers: json, body: '{}' }, granted)

      provision(due_date + 1.day)

      expect(stub).to have_been_requested.twice
    end

    it "passes on Pensive's reason for refusing" do
      stub_request(:put, extensions_url).to_return(status: 400, headers: json, body: { detail: 'due_time is earlier than the deadline' }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /due_time is earlier/)
    end

    it 'reads the messages out of a validation error' do
      stub_request(:put, extensions_url)
        .to_return(status: 422, headers: json, body: { detail: [ { msg: 'Field required' } ] }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /Field required/)
    end

    it 'does not treat an unconfirmed response as success' do
      stub_request(:put, extensions_url).to_return(status: 200, headers: json, body: { student: nil }.to_json)

      expect { provision(due_date + 1.day) }.to raise_error(Lmss::Pensive::RequestError, /did not confirm/)
    end

    it 'refuses an assignment left over from a previously linked class' do
      link.update!(external_course_id: 'newclass')

      expect { facade.provision_extension('newclass', 'student@example.com', 'hw1', due_date.iso8601) }
        .to raise_error(PensiveFacade::PensiveAPIError, /different Pensive class/)
      expect(a_request(:any, /pensive/)).not_to have_been_made
    end

    it 'refuses an assignment that was never synced' do
      expect { facade.provision_extension('abc123', 'student@example.com', 'other', due_date.iso8601) }
        .to raise_error(PensiveFacade::PensiveAPIError, /Sync assignments/)
    end
  end
end

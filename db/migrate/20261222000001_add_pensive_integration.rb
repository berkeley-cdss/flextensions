class AddPensiveIntegration < ActiveRecord::Migration[8.1]
  def change
    add_column :course_settings, :enable_pensive, :boolean, default: false, null: false
    add_column :course_settings, :pensive_course_url, :string
    # The assignment's page in its LMS, for LMSs whose URLs cannot be built from ids.
    add_column :assignments, :lms_url, :string
  end
end

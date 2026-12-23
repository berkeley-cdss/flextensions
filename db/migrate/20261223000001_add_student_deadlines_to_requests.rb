class AddStudentDeadlinesToRequests < ActiveRecord::Migration[8.1]
  def change
    # The student's own deadlines without an extension, when they differ from the
    # assignment's (e.g. their section has its own). Null: same as the assignment.
    add_column :requests, :student_due_date, :datetime
    add_column :requests, :student_late_due_date, :datetime
  end
end

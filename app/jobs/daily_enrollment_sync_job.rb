class DailyEnrollmentSyncJob < ApplicationJob
  queue_as :default

  SPREAD_WINDOW = 1.hour

  # Find recently imported courses that are due for a roster refresh, then
  # distribute their syncs across the next hour instead of creating a burst of
  # Canvas API traffic at 3:00 AM.
  def perform
    sweep_started_at = Time.current
    # Only the IDs need to survive eligibility checks to compute the spacing.
    course_ids = candidate_courses(sweep_started_at).find_each.filter_map do |course|
      course.id if AutomaticEnrollmentSyncJob.due?(course, at: sweep_started_at) &&
                   AutomaticEnrollmentSyncJob.sync_user_for(course).present?
    end

    course_ids.each_with_index do |course_id, index|
      delay = SPREAD_WINDOW.to_f * index / course_ids.length
      AutomaticEnrollmentSyncJob.set(wait: delay).perform_later(course_id)
    end

    course_ids.length
  end

  private

  def candidate_courses(at)
    Course.joins(:course_to_lmss)
          .where(courses: { created_at: (at - AutomaticEnrollmentSyncJob::MAX_COURSE_AGE).. })
          .where(course_to_lmss: { lms_id: CANVAS_LMS_ID })
          .where.not(course_to_lmss: { external_course_id: nil })
          .distinct
  end
end

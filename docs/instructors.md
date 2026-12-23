---
title: Flextensions for Instructors
permalink: /instructors/
---

# Setting Up Flextensions for Instructors

This guide will get you started with using Flextensions as an instructor.
When you're ready, view the [integration guide](/integrations/).

## Importing a Course

After logging into Flextensions, navigate to the **Courses** page.

1. Click **Import courses from Canvas** to view the list of Canvas courses you’re associated with.

   > If you are not already listed as an instructor and need to import a course, click the blue link text under "If you are an instructor, import a course" to access the import interface.
   > [https://flextensions.berkeley.edu/courses/new](https://flextensions.berkeley.edu/courses/new)

2. On the **Import Courses** page, toggle the switch on the left for each course you'd like to import.

3. Click **Import Selected Courses** to finalize the process.
   > Courses you are enrolled in but do not have permissions to manage will appear at the bottom for reference only.

## Course Assignments

On the **Courses** page, click a blue course name (e.g., **CS 161**, **CS 168**) to access that course’s management dashboard.

### Syncing Assignments

If you have added new assignments in Canvas (or Gradescope or Pensive, if configured), you can click **Sync Assignments** to import the latest assignments into Flextensions.

#### Moving a deadline

Canvas and Gradescope keep using a student's extension even when the class deadline moves past it, so a student with an older extension can end up with an earlier deadline than the rest of the class. Flextensions doesn't change these dates for you.

After moving a deadline later, click **Sync Assignments**, then check the dates of students with approved extensions in the LMS and remove any extensions they no longer need. After the sync:

- Affected requests show 0 days, and their pages explain what happened.
- Pending requests for a date that is no longer later than the deadline can't be approved. Edit the request to choose a later date, or deny it.

### Enabling Assignments

To allow students to request extensions for an assignment, toggle the **Enable** switch on the right side of that assignment’s row.

> 📝 If the course itself is not yet enabled, a warning banner will appear. You must first enable the course under **Course Settings** before students can access it.

## Course Extension Requests

Navigate to the **Requests** tab in the left sidebar to review and manage all extension requests.

### Viewing Extension Requests

In order to access the full details of a request, select any one of its **three viewing options:**
- The student's name
- The assignment name
- The status of the request (Pending, Approved, or Denied)

These will all take you to the same page of request details for any single request.

#### Editing Extension Requests

1. Click one of the **three viewing options** on the Requests page.
2. In the Extension Request Details page, click **Edit Request**.
3. Update the **Requested Due Date** or select a new date from the date picker.
4. Optionally revise the **Reason for Extension** field.
5. The system will auto-calculate the number of extension days.
6. Click **Update Request** to save changes.

## Approving or Denying Requests

You can respond to requests in two ways:

**Method 1: Requests Overview Page**
1. Go to the **Requests** tab.
2. Locate a pending request.
3. Click the green **Approve** or red **Deny** button in the Actions column.

**Method 2: Extension Request Details Page**
1. Click one of the **three viewing options** of a request.
2. Review assignment details and student’s explanation.
3. Click **Approve** or **Deny** at the bottom.
4. The request status will update in real time.

## Viewing Request History
To view all requests made in the course, click the **View all Requests** button at the top right.

# Course Enrollments

The **Enrollments** tab shows all instructors and students currently associated with the course, including their names, student IDs, email addresses, and roles.

## Syncing Enrollments

1. Navigate to the **Enrollments** tab.
2. Click **Sync Enrollments** (below the enrollments table) to pull the update enrollment data from Canvas.

The list will refresh with updated data, including new students and instructors, and will remove users no longer in the course.

> [!NOTE]
> Flextensions also refreshes enrollments automatically each day between 3:00 and 4:00 AM Pacific for courses imported into Flextensions within the past five weeks. An automatic refresh is skipped when that course's roster was synced less than six hours earlier. You can still use **Sync Enrollments** when you need an update sooner.

## Filtering Student Requests
By clicking the name of a student in the **Enrollments** tab, you can filter the requests to only show those made by that student. This is useful for quickly reviewing all requests from a specific student.

# Course General Settings

The **Settings** tab lets you define how your course handles extension requests.

## Auto-approval Settings

Control when and how requests are automatically approved:

- **Auto-approve within days**
  Automatically approves requests made within the specified number of days before the assignment due date. Leave blank to disable.

- **Auto approve extended requests within days**
  From the Enrollments page, you can mark a student to allow for 'Extended Requests'. When enabled, this setting allows a limited number of students to have requests automatically approved over a longer window. This is useful for students with known extenuating circumstances or accommodations.

- **Maximum requests to auto-approve**
  Sets a per-student limit on auto-approved requests. Use `0` for no limit.

- **Approval minimum hours before deadline**
  _This setting is enabled by default with a value of `0`._

  When enabled, a request is only auto-approved if the student submits it at least this many hours before the assignment's deadline. Requests made later are held for manual review instead. A value of `0` still requires the deadline to not have already passed, so late requests are never silently auto-approved. Recommended values are `0` (block only after the deadline) or `24` (require requests at least a day ahead). Disable the toggle to skip this check entirely.

After setting these options, click **Save Settings** to save.

### Extend Late Due Date Automatically

_This setting is enabled by default._

When enabled, the late due date will be automatically extended by the same amount of time as the original extension when an extension is granted. This setting can be toggled on or off by instructors.

If you use "Slip Days" or otherwise accept late submissions you can enable this, so students who go beyond their extended due date will have the option to submit late work until the late due date.

You may wish to disable this if you do not want students to have the option to submit late work, or if you set the late due date to a very distant date (e.g., end of semester) and do not want it to be extended further.

If you do not set late due dates (assignment close date in Canvas), this setting will have no effect.

## Gradescope Integration

If you use Gradescope for grading, you can integrate it with Flextensions to automatically sync extension data.

* You must invite the user `gradescope-bot@berkeley.edu` as a TA (or Reader) in your Gradescope course to enable this integration.
* Paste the URL of your Gradescope course into the **Gradescope Course URL** field in the Settings tab.
* Click **Save Settings** to enable the integration.
* Sync assignments to pull in the latest data from Gradescope.

## Pensive Integration

If you use Pensive, Flextensions can import its assignments and post approved extensions to it. On the **Course Details** page:

* Turn on **Link Pensive class** and paste the URL of any page in your Pensive class.
* Add the email address shown there to your Pensive class as an **instructor**.
* Save, then sync assignments.

Pensive handles extensions a little differently from Canvas and Gradescope:

* Extensions are whole days, and the deadline keeps its original time of day. If you approve a date with a later time, Flextensions rounds up to the next day so the student never gets less time than you approved.
* The late deadline always moves by the same number of days, even if you turned off extending late due dates.
* If a student's section has its own deadline in Pensive, the days are added to that deadline. Flextensions only shows the assignment's main deadline.
* An extension that is longer than the new one is kept. To shorten or remove an extension, change it in Pensive.

## Course Email Settings

The **Email Settings** tab (at the top of the Settings page) controls how students receive notifications about their extension requests.

### Course Email Setup

Enable or disable email notifications as needed. When enabled, Flextensions sends students an email when their request is approved or denied.

You can specify a **Course Reply Email Address** for outgoing emails. This will be used as the "reply-to" address if students respond to notification emails.

💡 Ensure this address is monitored regularly by course staff.

After setting these options, click **Save Settings** to save.

### Pending Request Notifications

Flextensions can email course staff a reminder of how many extension requests are
still waiting for a decision. Choose how often you want that reminder under
**Pending Request Notifications**, and enter the address it should go to:

| Setting | When it is sent |
|---------|-----------------|
| No notifications | Never (the default) |
| Hourly | At the top of every hour |
| Daily | 4:00 PM PT every day |
| Once weekly (Thursdays) | 4:00 PM PT on Thursdays |

Reminders are only sent when the course actually has pending requests, so a quiet
course will not receive hourly email.

### Email Template Customization

Every student receives a confirmation email from Flextensions as soon as their
request is submitted (including requests staff submit on their behalf). It
summarizes the request and says whether it is pending review or was approved
automatically. This receipt is always sent and is not customizable.

In the **Email Templates** tab, you can turn on approval and denial
notifications and customize two separate templates:

- **Approval Email**: sent when a request is approved by course staff or
  automatically.
- **Denial Email**: sent when course staff deny a request. Students who cancel
  their own request are not emailed.

Each template has its own subject line and body. Use the provided dynamic
variables to personalize each email. Line breaks are preserved, and the
message is delivered inside a Flextensions-branded layout with a button that
links back to the request.

**Available Variables**:

- **Student Information**
  `{{student_name}}, {{student_email}}, {{student_id}}`

- **Course Information**
  `{{course_name}}, {{course_code}}, {{assignment_name}}, {{request_url}}`

- **Request Information**
  `{{request_details_table}}` inserts a formatted summary (one line per
  field) of the assignment, status, due dates, days requested, and the
  student's reason.
  The individual fields are also available:
  `{{original_due_date}}, {{new_due_date}}, {{requested_due_date}}, {{requested_days}}, {{status}}`
  (`{{extension_days}}` is an older name for `{{requested_days}}` and still
  works in existing templates.)

Each variable on the page has a copy button next to it.

Click **Reset to Default** on a template to restore that template's system
default. A template saved blank is also reset to the default.

### Staff Copies of Student Notifications

Turn on **CC Course Staff on Student Notifications** to have every email sent
to a student (submission confirmations, approvals, and denials) also sent to
the Course Reply Email Address. This is off by default and requires a reply
address to be set.

## Course Extension Request Form

Use the **Form** tab to customize the student request form.
> The following options are required fields and cannot be removed:
> Assignment Name, Requested Due Date, Reason for Extension.

### Customizing the Reason Question

The reason question is always shown and always required, but you can change its wording. Enter new **Question text** to replace the default "Why do you need this extension?" on the student form and on request pages. Leave it blank to keep the default.

### Writing Custom Descriptions

You can provide custom description text for:

- **Why do you need this extension?** (the reason question)
- **Additional Documentation**

These appear directly on the form and help guide student responses.

### Creating Custom Questions

You can add up to **two additional questions** to gather more context:

- **Title**: The main question shown to students.
- **Description**: Additional clarification or instructions.

### Setting Question Display

Each custom question as well as the **Additional Documentation** question can be configured to be:

- **Hidden**: Not shown on the form
- **Optional**: Shown but not required
- **Required**: Must be answered to submit the form

Once configured, click **Update** at the bottom of the page to save your settings.

---

## [Integration Guide](/integrations/)

Flextensions supports integrations with:

* Slack Webhooks
* Google Sheets
* Gradescope
* Pensive

---

# Deleting a Course
To delete a course, navigate to the **Settings** tab and scroll to the bottom of the page. Click **Delete Course**. This option is only available when student extension requests are not enabled for the course.

> ⚠️ Deleting a course is permanent and cannot be undone. All data associated with the course will be lost.

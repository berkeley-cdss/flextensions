---
title: Flextensions Updates
permalink: /updates/
---

# Flextensions Updates

This page highlights major updates and changes to Flextensions.
For a complete list of releases, see the [GitHub Releases page](https://github.com/berkeley-cdss/flextensions/releases).

---

## November 30, 2026 — Moving Deadlines

- Flextensions no longer approves a request for a date that isn't later than the assignment's current due date, which would have given that student an earlier deadline than the class. Pages and emails no longer show negative days, and affected requests now explain what happened. Canvas and Gradescope can still hold an older extension after a deadline moves, so see [Moving a deadline](/instructors/#moving-a-deadline).
- The **Reject** buttons are now labeled **Deny** (and **Deny Selected** in batch edit), matching the "Denied" status.

## November 30, 2026 — Approvals Wait for the LMS

A request is only marked approved once Canvas or Gradescope confirms the extension was created. If the LMS doesn't confirm it, the request stays pending and staff see why the approval failed.

## November 19, 2026 — Current Deadline on the Request Page

When a student already has an approved extension for an assignment, the staff request page shows their current due date and whether the new request was submitted before or after it.

## November 5, 2026 — Approve Denied Requests

Staff can now approve a request that was previously denied, for example one denied by mistake.

## September 28, 2026 — Clearer Assignment Names

When Canvas and Gradescope have assignments with the same name, the assignment dropdown adds the LMS name (e.g., `Homework 1 [Gradescope]`) so they can be told apart.

## September 15, 2026 — Email Template Variable Rename

The `{{extension_days}}` email variable is now `{{requested_days}}`. Existing templates that use the old name keep working. Courses that never edited their approval email now automatically receive future improvements to the default text, just like the denial email.

## September 12, 2026 — Custom Reason Question

Instructors can change the wording of the "Why do you need this extension?" question on the request form in **Form Settings**. After logging in, you're now taken back to the page you were trying to open.

## September 9, 2026 — Denial Email Templates & Submission Receipts

Approval and denial notifications now use separate, individually editable email templates, delivered in a cleaner Flextensions-branded layout. Every student also receives a confirmation email as soon as an extension request is submitted.

## February 27, 2026 — Better Late Due Date Support

Auto-extend the late due date by the same amount of time as the original extension when an extension is granted. This setting can be enabled or disabled by instructors.

## November 15, 2025 — Gradescope Integration

Added support for Gradescope.

## August 16, 2025 — Initial Release

Flextensions launched for the Fall 2025 semester! 🎉

- Students can log in via bCourses and view all their granted extensions in one place.
- Course staff can view and manage extension requests for all assignments in their course.
- Instructors can grant extensions to students with a few clicks.
- Automated email notifications are sent when extensions are granted.
- Slack notifications are supported for new extension requests.

# Testing Guide for Flextensions

| Test Type | Command |
|-----------|---------|
| RSpec Tests (no a11y) | `bundle exec rspec --tag '~a11y'` |
| Cucumber Tests (no a11y) | `bundle exec cucumber --tags 'not @a11y and not @skip'` |
| All Regular Tests | `bundle exec rspec --tag '~a11y' && bundle exec cucumber --tags 'not @a11y and not @skip'` |
| Accessibility Tests (RSpec) | `bundle exec rspec --tag a11y` |
| Accessibility Tests (Cucumber) | `bundle exec cucumber --tags @a11y` |
| All Tests (including a11y) | `bundle exec rspec && bundle exec cucumber --tags 'not @skip'` |
| Visual Snapshots | `VISUAL_SNAPSHOTS=1 bundle exec rspec --tag a11y` |
| Lint Code (RuboCop) | `bundle exec rubocop` |
| Auto-fix Lint Issues | `bundle exec rubocop -A` |
| Validate Swagger API | `npx @redocly/cli lint app/assets/swagger/swagger.json --extends=minimal` |

## Writing Tests

> [!NOTE]
> Many of the tests do not currently follow these patterns...

**Avoid directly creating objects in your tests. Instead, use factories or fixtures to set up your test data.**

* Both Cucumber and Rspec have already seeded the database, with required models.
* Rspec specs and Cucumber features are each run within a transaction.

## Visual Diffs

Every `:a11y` RSpec feature scenario doubles as a visual snapshot. Adding a page to
`spec/features/accessibility_spec.rb` (or tagging any feature example `:a11y`) gets it
both an axe audit and a screenshot; there is no separate list of pages to maintain.

On each pull request the **Visual Diffs** workflow (`.github/workflows/visual.yml`)
screenshots the PR and compares it with `main`. When something differs it comments on
the PR with a link to a report showing the before, after and difference images. The check
does not fail on differences. Whether a change is intended is for the reviewer to judge.

Reports are hosted from the [flextensions-reports](https://github.com/berkeley-cdss/flextensions-reports)
repository, which also always holds the latest screenshots from `main` under `main/`. A
PR's report lives under `pr/<number>/` and is removed when the PR closes. Publishing there
uses the `VISUAL_REPORTS_DEPLOY_KEY` secret (a deploy key with write access to that
repository). PRs from forks and Dependabot cannot read it, so their comment or job summary
links to a downloadable report artifact instead: unzip it and open `index.html`.

To do the same locally (needs Chrome and ImageMagick):

```sh
# on main (or any commit to compare against)
VISUAL_SNAPSHOTS=1 VISUAL_SNAPSHOT_DIR=tmp/visual/baseline bundle exec rspec --tag a11y
# on your branch
VISUAL_SNAPSHOTS=1 bundle exec rspec --tag a11y
ruby script/visual_diff.rb --baseline tmp/visual/baseline --current tmp/visual/current --output tmp/visual/report
open tmp/visual/report/index.html
```

Snapshots only compare cleanly between runs on the same machine and Chrome version, so
generate both sides locally and do not compare against images downloaded from CI.

Two runs of the same code must produce identical images. `spec/support/visual_snapshots.rb`
freezes the clock, rewinds factory sequences, resets database ids, and disables animations
to make that true. If a page shows something else that varies between runs (random data,
the browser's own clock), pin it there or in the scenario; otherwise it will show up as a
difference on every PR.

## Stuff Missing Tests

* We need more direct coverage for CanvasFacade, GradescopeFacade and the Gradescope API Client.

## Working with Factories

```rb
  let(:course) { create(:course, :with_staff, course_name: 'Test Course', canvas_id: '456', course_code: 'TST101') }
```

* Use `traits` or nested factories to create all necessary associations and attributes, like enrolling users in courses.
* You can then use `course.users`, `course.students`, etc. to access associated users.
   * Or, if those methods do not exist, it might be a good idea to add them to the app.

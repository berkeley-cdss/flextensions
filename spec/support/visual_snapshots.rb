# frozen_string_literal: true

require 'base64'
require 'digest'
require 'fileutils'
require 'json'

# The capture hook below must be defined after the :a11y hooks so that it runs
# before they reset the browser session (RSpec runs `after` hooks in reverse).
require_relative 'accessibility_helper'

# Visual snapshots of every `:a11y` feature scenario.
#
# Run with:
#
#   VISUAL_SNAPSHOTS=1 bundle exec rspec --tag a11y
#
# Each scenario navigates to a page as usual. Instead of the axe audit, the
# final rendered page is saved as a full-page PNG in tmp/visual/current,
# alongside a metadata.json manifest. script/visual_diff.rb compares two such
# directories.
#
# Everything that makes two runs of the same code differ is pinned here: the
# clock, the release shown in the footer, factory sequences, primary keys, the
# viewport and CSS animations.
module VisualSnapshots
  # A weekday, mid-semester. It has to be later than the real date: the browser
  # keeps its own clock and would discard session cookies issued "in the past".
  FROZEN_TIME = Time.utc(2040, 3, 14, 19, 0, 0)

  RELEASE_COMMIT = ('0' * 40).freeze

  VIEWPORT = { width: 1400, height: 1400 }.freeze

  STABILIZING_CSS = <<~CSS.squish
    *, *::before, *::after {
      animation: none !important;
      transition: none !important;
      caret-color: transparent !important;
      scroll-behavior: auto !important;
    }
  CSS

  # Resolves once web fonts have loaded and two frames have been painted.
  SETTLE_SCRIPT = <<~JS
    const done = arguments[arguments.length - 1];
    const style = document.createElement('style');
    style.textContent = arguments[0];
    document.head.appendChild(style);
    document.fonts.ready.then(() => {
      requestAnimationFrame(() => requestAnimationFrame(() => done()));
    });
  JS

  class << self
    def enabled?
      ENV['VISUAL_SNAPSHOTS'].present?
    end

    def output_dir
      Pathname.new(ENV.fetch('VISUAL_SNAPSHOT_DIR', 'tmp/visual/current')).expand_path(Rails.root)
    end

    def start
      FileUtils.rm_rf(output_dir)
      FileUtils.mkdir_p(output_dir)
      @snapshots = {}
      @failed = {}
      @browser = nil
    end

    # Factory sequences and database ids otherwise depend on which examples ran
    # earlier, and both show up in rendered pages ("Course 7", "Request #12").
    def reset_generated_values
      FactoryBot.rewind_sequences
      connection = ActiveRecord::Base.connection
      connection.tables.each { |table| connection.reset_pk_sequence!(table) }
    end

    def key_for(example)
      example.metadata[:snapshot] || example.full_description.parameterize
    end

    def capture(page, example)
      key = key_for(example)
      if example.exception
        @failed[key] = example.full_description
        return
      end

      png = screenshot(page)
      File.binwrite(output_dir.join("#{key}.png"), png)
      @failed.delete(key)
      @snapshots[key] = {
        name: example.full_description,
        file: "#{key}.png",
        sha256: Digest::SHA256.hexdigest(png),
        width: png[16, 4].unpack1('N'),
        height: png[20, 4].unpack1('N')
      }
    end

    def finish
      manifest = {
        version: 1,
        commit: ENV['VISUAL_SNAPSHOT_COMMIT'].presence || `git rev-parse HEAD 2>/dev/null`.strip.presence,
        browser: @browser,
        viewport: VIEWPORT,
        snapshots: @snapshots.sort.to_h,
        failed: @failed.sort.to_h
      }
      File.write(output_dir.join('metadata.json'), "#{JSON.pretty_generate(manifest)}\n")
    end

    private

    # Captures the whole document, not just the visible viewport, through the
    # Chrome DevTools Protocol. The viewport and pixel density are overridden so
    # the result does not depend on the window size or the host's display.
    def screenshot(page)
      browser = page.driver.browser
      @browser ||= { name: browser.capabilities.browser_name, version: browser.capabilities.browser_version }

      browser.execute_cdp('Emulation.setDeviceMetricsOverride', **VIEWPORT, deviceScaleFactor: 1, mobile: false)
      page.evaluate_async_script(SETTLE_SCRIPT, STABILIZING_CSS)

      size = browser.execute_cdp('Page.getLayoutMetrics').fetch('cssContentSize')
      clip = { x: 0, y: 0, width: size['width'], height: size['height'], scale: 1 }
      data = browser.execute_cdp('Page.captureScreenshot', format: 'png', captureBeyondViewport: true, clip: clip)
      Base64.decode64(data.fetch('data'))
    end
  end
end

if VisualSnapshots.enabled?
  # The footer shows the running release (see DeploymentInfo). Left alone it
  # would make every page differ on every commit.
  ENV['GIT_COMMIT'] = VisualSnapshots::RELEASE_COMMIT
  ENV.delete('DEPLOY_TIMESTAMP')

  RSpec.configure do |config|
    config.before(:suite) { VisualSnapshots.start }
    config.after(:suite) { VisualSnapshots.finish }

    config.before(:each, :a11y, type: :feature) do
      VisualSnapshots.reset_generated_values
      travel_to VisualSnapshots::FROZEN_TIME
    end

    config.after(:each, :a11y, type: :feature) do |example|
      VisualSnapshots.capture(page, example)
    end
  end
end

#!/usr/bin/env ruby
# frozen_string_literal: true

# Compares two directories of visual snapshots and writes a report.
#
#   ruby script/visual_diff.rb --baseline tmp/visual/baseline \
#                              --current tmp/visual/current \
#                              --output tmp/visual/report
#
# Each directory is what `VISUAL_SNAPSHOTS=1 bundle exec rspec --tag a11y`
# produces: PNG files and a metadata.json manifest (see
# spec/support/visual_snapshots.rb). The output directory receives:
#
#   index.html    the report, with before / after / difference images
#   summary.md    a short Markdown summary (job summary and PR comment)
#   summary.json  the same results for other tooling
#
# Plain Ruby with no gem dependencies, so it runs without the app's bundle.
# ImageMagick decodes the images and draws the difference image; the pixels are
# counted here, because ImageMagick's own count means different things in
# different versions.

require 'cgi'
require 'fileutils'
require 'json'
require 'open3'
require 'optparse'

class VisualDiff
  STATUSES = %i[changed new removed failed unchanged].freeze
  HEADINGS = {
    changed: 'Changed',
    new: 'New',
    removed: 'Removed',
    failed: 'Not captured (scenario failed)',
    unchanged: 'Unchanged'
  }.freeze
  # A pixel counts as different when any of its red, green or blue values (0-255)
  # differs by more than this. That absorbs anti-aliasing noise without hiding
  # real changes.
  CHANNEL_TOLERANCE = 2
  SUMMARY_ROW_LIMIT = 40

  Result = Struct.new(:key, :name, :status, :detail, :pixels, :ratio, :images, keyword_init: true)

  # A directory of snapshots plus its manifest. A missing directory or manifest
  # is an empty set, so the first run on a repository still produces a report.
  class SnapshotSet
    attr_reader :dir, :manifest

    def initialize(dir)
      @dir = dir
      path = File.join(dir.to_s, 'metadata.json')
      @manifest = File.exist?(path) ? JSON.parse(File.read(path)) : {}
    end

    def present? = !manifest.empty?
    def snapshots = manifest.fetch('snapshots', {})
    def failed = manifest.fetch('failed', {})
    def commit = manifest['commit']
    def short_commit = commit.to_s[0, 7]
    def browser = manifest['browser']&.values_at('name', 'version')&.compact&.join(' ')
    def path(key) = File.join(dir, snapshots.fetch(key).fetch('file'))
  end

  # ImageMagick 7 is `magick` / `magick compare`; version 6 (still the default
  # on Ubuntu) is `convert` / `compare`.
  def self.imagemagick
    return @imagemagick if defined?(@imagemagick)

    commands = [{ convert: %w[magick], compare: %w[magick compare] }, { convert: %w[convert], compare: %w[compare] }]
    @imagemagick = commands.find do |command|
      system(*command[:convert], '-version', out: File::NULL, err: File::NULL)
    rescue SystemCallError
      false
    end
  end

  attr_reader :baseline, :current, :output, :threshold, :url

  # threshold: fraction of pixels (0.0-1.0) allowed to differ before a snapshot
  # counts as changed.
  # url: where the output directory will be served from, if anywhere. The
  # Markdown summary then links each difference to its image.
  def initialize(baseline:, current:, output:, threshold: 0.0, url: nil)
    @baseline = SnapshotSet.new(baseline)
    @current = SnapshotSet.new(current)
    @output = output
    @threshold = threshold
    @url = url&.chomp('/')
  end

  def run
    FileUtils.rm_rf(output)
    FileUtils.mkdir_p(output)
    write('index.html', html)
    write('summary.md', markdown)
    write('summary.json', JSON.pretty_generate(json))
    self
  end

  def results
    @results ||= (baseline.snapshots.keys | current.snapshots.keys | current.failed.keys).sort.map { |key| compare(key) }
  end

  def counts
    @counts ||= STATUSES.to_h { |status| [status, results.count { |result| result.status == status }] }
  end

  def changes?
    counts.except(:unchanged).values.sum.positive?
  end

  def warnings
    list = []
    list << 'No baseline snapshots were available, so every snapshot is reported as new.' unless baseline.present?
    if baseline.browser && current.browser && baseline.browser != current.browser
      list << "The baseline was rendered with #{baseline.browser} and this run with #{current.browser}. " \
              'Some differences may be rendering noise rather than changes in the app.'
    end
    list
  end

  def headline
    return 'no changes' unless changes?

    counts.except(:unchanged).reject { |_, count| count.zero? }.map { |status, count| "#{count} #{status}" }.join(', ')
  end

  def markdown
    lines = ["### Visual diffs: #{headline}", '']
    lines << "#{results.size} snapshots compared#{commit_range}; #{counts[:unchanged]} unchanged."
    warnings.each { |warning| lines << '' << "> [!WARNING]" << "> #{warning}" }
    lines.concat(markdown_table) if changes?
    "#{lines.join("\n")}\n"
  end

  def json
    {
      baseline: { commit: baseline.commit, browser: baseline.browser },
      current: { commit: current.commit, browser: current.browser },
      counts: counts,
      warnings: warnings,
      results: results.map { |result| result.to_h.except(:images) }
    }
  end

  private

  def compare(key)
    before = baseline.snapshots[key]
    after = current.snapshots[key]
    name = (after || before)&.fetch('name', key) || current.failed[key]

    if after.nil?
      status = current.failed.key?(key) ? :failed : :removed
      images = before ? { baseline: copy(baseline, key) } : {}
      Result.new(key: key, name: name, status: status, images: images)
    elsif before.nil?
      Result.new(key: key, name: name, status: :new, images: { current: copy(current, key) })
    elsif before['sha256'] == after['sha256']
      Result.new(key: key, name: name, status: :unchanged, images: {})
    else
      compare_images(key, name, before, after)
    end
  end

  def compare_images(key, name, before, after)
    sizes = [before, after].map { |meta| meta.values_at('width', 'height') }
    if sizes.uniq.size > 1
      detail = "size #{sizes.map { |size| size.join('×') }.join(' → ')}"
      return changed(key, name, detail: detail)
    end

    diff_path = File.join(output, 'diff', "#{key}.png")
    FileUtils.mkdir_p(File.dirname(diff_path))
    width, height = sizes.first
    pixels = differing_pixels(rgb(baseline.path(key)), rgb(current.path(key)), width)
    ratio = pixels.to_f / (width * height)

    if ratio <= threshold
      return Result.new(key: key, name: name, status: :unchanged, pixels: pixels, ratio: ratio, images: {})
    end

    draw_difference(baseline.path(key), current.path(key), diff_path)
    changed(key, name, detail: format('%.2f%% of pixels', ratio * 100), pixels: pixels, ratio: ratio,
                       diff: "diff/#{key}.png")
  end

  def changed(key, name, detail:, pixels: nil, ratio: nil, diff: nil)
    images = { baseline: copy(baseline, key), current: copy(current, key), diff: diff }.compact
    Result.new(key: key, name: name, status: :changed, detail: detail, pixels: pixels, ratio: ratio, images: images)
  end

  def imagemagick
    self.class.imagemagick or raise 'ImageMagick is required: neither `magick` nor `convert` was found on PATH'
  end

  # The image as raw bytes: three per pixel, row by row.
  def rgb(path)
    data, error, status = Open3.capture3(*imagemagick[:convert], path, '-alpha', 'off', '-depth', '8', 'rgb:-',
                                         binmode: true)
    raise "Could not decode #{path}: #{error.strip}" unless status.success?

    data
  end

  # Identical rows are skipped with a string comparison, so the per-pixel loop
  # only runs over the parts of the page that actually changed.
  def differing_pixels(before, after, width)
    row_bytes = width * 3
    count = 0
    (0...before.bytesize).step(row_bytes) do |offset|
      row_before = before.byteslice(offset, row_bytes)
      row_after = after.byteslice(offset, row_bytes)
      next if row_before == row_after

      a = row_before.unpack('C*')
      b = row_after.unpack('C*')
      (0...row_bytes).step(3) do |i|
        count += 1 if (a[i] - b[i]).abs > CHANNEL_TOLERANCE ||
                      (a[i + 1] - b[i + 1]).abs > CHANNEL_TOLERANCE ||
                      (a[i + 2] - b[i + 2]).abs > CHANNEL_TOLERANCE
      end
    end
    count
  end

  # `compare` exits 0 (same), 1 (different) or 2 (error).
  def draw_difference(before, after, diff_path)
    _, error, status = Open3.capture3(*imagemagick[:compare], '-fuzz', '1%', before, after, diff_path)
    raise "Could not draw #{diff_path}: #{error.strip}" if status.exitstatus.nil? || status.exitstatus > 1
  end

  def copy(set, key)
    side = set.equal?(baseline) ? 'baseline' : 'current'
    relative = File.join(side, "#{key}.png")
    target = File.join(output, relative)
    FileUtils.mkdir_p(File.dirname(target))
    FileUtils.cp(set.path(key), target)
    relative
  end

  def write(name, content)
    File.write(File.join(output, name), content)
  end

  def commit_range
    return '' unless current.commit

    baseline.commit ? " (`#{baseline.short_commit}` → `#{current.short_commit}`)" : " (`#{current.short_commit}`)"
  end

  def markdown_table
    rows = results.reject { |result| result.status == :unchanged }.sort_by { |result| STATUSES.index(result.status) }
    lines = ['', '| Scenario | Status | Difference |', '| --- | --- | --- |']
    rows.first(SUMMARY_ROW_LIMIT).each do |result|
      lines << "| #{result.name.gsub('|', '\\|')} | #{result.status} | #{markdown_detail(result)} |"
    end
    lines << '' << "…and #{rows.size - SUMMARY_ROW_LIMIT} more in the report." if rows.size > SUMMARY_ROW_LIMIT
    lines
  end

  # Links to the most useful image for the result: the difference if there is
  # one, otherwise the page as it is now (or was, if it has been removed).
  def markdown_detail(result)
    image = result.images.values_at(:diff, :current, :baseline).compact.first
    return result.detail.to_s unless url && image

    "[#{result.detail || 'view'}](#{url}/#{image})"
  end

  def h(text) = CGI.escapeHTML(text.to_s)

  def html
    <<~HTML
      <!doctype html>
      <html lang="en">
      <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>Visual diffs: #{h(headline)}</title>
      <style>#{CSS}</style>
      </head>
      <body>
      <header>
        <h1>Visual diffs: #{h(headline)}</h1>
        <p>#{h(results.size)} snapshots compared. Baseline #{html_side(baseline)}, current #{html_side(current)}.</p>
        #{warnings.map { |warning| %(<p class="warning">#{h(warning)}</p>) }.join("\n")}
        <nav>#{STATUSES.reject { |status| counts[status].zero? }.map { |status| %(<a href="##{status}">#{h(HEADINGS[status])} (#{counts[status]})</a>) }.join(' ')}</nav>
      </header>
      <main>
      #{STATUSES.reject { |status| counts[status].zero? }.map { |status| html_section(status) }.join("\n")}
      </main>
      </body>
      </html>
    HTML
  end

  def html_side(set)
    return 'not available' unless set.present?

    [("<code>#{h(set.short_commit)}</code>" if set.commit), ("(#{h(set.browser)})" if set.browser)].compact.join(' ')
  end

  def html_section(status)
    items = results.select { |result| result.status == status }
    body = if status == :unchanged
             "<ul>#{items.map { |result| "<li>#{h(result.name)}</li>" }.join}</ul>"
           else
             items.map { |result| html_result(result) }.join("\n")
           end
    tag = status == :unchanged ? 'details' : 'section'
    title = "#{h(HEADINGS[status])} (#{items.size})"
    heading = status == :unchanged ? "<summary>#{title}</summary>" : "<h2>#{title}</h2>"
    %(<#{tag} id="#{status}">#{heading}#{body}</#{tag}>)
  end

  def html_result(result)
    figures = result.images.map do |label, path|
      %(<figure><figcaption>#{h(label)}</figcaption><a href="#{h(path)}"><img loading="lazy" src="#{h(path)}" alt="#{h(label)}: #{h(result.name)}"></a></figure>)
    end
    detail = result.detail ? %( <span class="detail">#{h(result.detail)}</span>) : ''
    %(<article><h3>#{h(result.name)}#{detail}</h3><div class="images">#{figures.join}</div></article>)
  end

  CSS = <<~CSS
    :root { color-scheme: light dark; --border: #d0d7de; --muted: #57606a; --warn: #9a6700; }
    @media (prefers-color-scheme: dark) { :root { --border: #30363d; --muted: #8b949e; --warn: #d29922; } }
    body { font: 15px/1.5 system-ui, sans-serif; margin: 0; padding: 0 24px 48px; }
    header { position: sticky; top: 0; background: Canvas; padding: 16px 0 8px; border-bottom: 1px solid var(--border); z-index: 1; }
    h1 { font-size: 20px; margin: 0; }
    h2 { font-size: 18px; margin: 32px 0 8px; }
    h3 { font-size: 15px; margin: 0 0 8px; }
    header p { margin: 4px 0; color: var(--muted); }
    header p.warning { color: var(--warn); }
    nav a { margin-right: 16px; }
    article { border: 1px solid var(--border); border-radius: 6px; padding: 12px; margin-bottom: 16px; }
    .detail { color: var(--muted); font-weight: normal; margin-left: 8px; }
    .images { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 12px; }
    figure { margin: 0; }
    figcaption { color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: 0.04em; }
    img { max-width: 100%; border: 1px solid var(--border); display: block; }
    details { margin-top: 32px; }
    summary { cursor: pointer; font-size: 18px; font-weight: 600; }
  CSS
end

if $PROGRAM_NAME == __FILE__
  options = { threshold: 0.0 }
  parser = OptionParser.new do |opts|
    opts.banner = 'Usage: ruby script/visual_diff.rb --baseline DIR --current DIR --output DIR [options]'
    opts.on('--baseline DIR', 'Snapshots to compare against') { |value| options[:baseline] = value }
    opts.on('--current DIR', 'Snapshots from the code under review') { |value| options[:current] = value }
    opts.on('--output DIR', 'Where to write the report') { |value| options[:output] = value }
    opts.on('--url URL', 'Where the report will be served, to link images from the summary') do |value|
      options[:url] = value
    end
    opts.on('--threshold FRACTION', Float, 'Fraction of pixels that may differ (default 0)') do |value|
      options[:threshold] = value
    end
  end
  parser.parse!
  missing = %i[baseline current output].reject { |name| options[name] }
  abort "Missing --#{missing.join(', --')}\n\n#{parser}" if missing.any?

  diff = VisualDiff.new(**options).run
  puts diff.markdown
  puts "Report: #{File.join(options[:output], 'index.html')}"
end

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
  # A pixel counts as different when any of its red, green or blue values (0-255)
  # differs by more than this. That absorbs anti-aliasing noise without hiding
  # real changes.
  CHANNEL_TOLERANCE = 2
  SUMMARY_ROW_LIMIT = 40

  GROUPS = %w[Instructor Student Other].freeze

  Result = Struct.new(:key, :name, :status, :detail, :pixels, :ratio, :images, keyword_init: true) do
    # The report is organized by who is looking at which page. That is read out
    # of the scenario name, which for the a11y scenarios looks like
    # "Accessibility with dark theme Home page should be accessible for teacher".
    # Anything that does not fit is filed under "Other" with its full name.
    def group
      case name
      when /\bfor (teacher|instructor)\b/i then 'Instructor'
      when /\bfor student\b/i then 'Student'
      else 'Other'
      end
    end

    def variant
      theme = name[/\bwith (\w+) theme\b/i, 1]
      theme ? "#{theme.capitalize} theme" : 'Default'
    end

    def page
      return name if group == 'Other'

      name.sub(/\AAccessibility\s+/i, '').sub(/\bwith \w+ theme\s*/i, '').sub(/\s*should be accessible.*\z/i, '').strip
    end
  end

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

  attr_reader :baseline, :current, :output, :threshold, :url, :repo, :reports_repo, :pull_request, :title

  # threshold: fraction of pixels (0.0-1.0) allowed to differ before a snapshot
  # counts as changed.
  # url: where the output directory will be served from, if anywhere. The
  # Markdown summary then links each difference to its image.
  # repo, reports_repo: web addresses of the repository under test and of the
  # one the report is published to. With them, commits become links.
  # pull_request, title: the pull request being compared, linked from the top
  # of the report.
  def initialize(baseline:, current:, output:, threshold: 0.0, url: nil, repo: nil, reports_repo: nil,
                 pull_request: nil, title: nil)
    @baseline = SnapshotSet.new(baseline)
    @current = SnapshotSet.new(current)
    @output = output
    @threshold = threshold
    @url = url&.chomp('/')
    @repo = repo&.chomp('/')
    @reports_repo = reports_repo&.chomp('/')
    @pull_request = pull_request
    @title = title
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
      pull_request: pull_request && { number: pull_request, title: title, url: pull_request_url }.compact,
      baseline: { commit: baseline.commit, browser: baseline.browser },
      current: { commit: current.commit, browser: current.browser },
      counts: counts,
      warnings: warnings,
      results: results.map { |result| result.to_h.except(:images).merge(group: result.group, page: result.page, variant: result.variant) }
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
      Result.new(key: key, name: name, status: :unchanged, images: { current: copy(current, key) })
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
      return Result.new(key: key, name: name, status: :unchanged, pixels: pixels, ratio: ratio,
                        images: { current: copy(current, key) })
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

    " (#{[baseline, current].select(&:commit).map { |set| markdown_commit(set) }.join(' → ')})"
  end

  def commit_url(set) = ("#{repo}/commit/#{set.commit}" if repo && set.commit)
  def pull_request_url = ("#{repo}/pull/#{pull_request}" if repo && pull_request)

  def markdown_commit(set)
    link = commit_url(set)
    link ? "[`#{set.short_commit}`](#{link})" : "`#{set.short_commit}`"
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

  # { "Instructor" => { "Home page" => [results...] } }, in display order.
  def outline
    @outline ||= results.group_by(&:group).sort_by { |group, _| GROUPS.index(group) }.to_h do |group, items|
      [group, items.group_by(&:page).sort.to_h { |page, variants| [page, variants.sort_by(&:variant).reverse] }]
    end
  end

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
      <nav class="toc" aria-label="Pages">
        <p class="title">Visual diffs</p>
        #{html_repo_links}
        #{outline.map { |group, pages| html_toc_group(group, pages) }.join("\n")}
      </nav>
      <main>
      <header>
        #{html_pull_request}
        <h1>Visual diffs: #{h(headline)}</h1>
        <p>#{h(results.size)} snapshots compared.</p>
        <dl class="sides"><dt>Baseline</dt><dd>#{html_side(baseline)}</dd><dt>Current</dt><dd>#{html_side(current)}</dd></dl>
        #{warnings.map { |warning| %(<p class="warning">#{h(warning)}</p>) }.join("\n")}
        <p class="legend">#{STATUSES.reject { |status| counts[status].zero? }.map { |status| %(<span class="status #{status}">#{counts[status]} #{status}</span>) }.join(' ')}
          <button type="button" data-open="true">Expand all</button>
          <button type="button" data-open="false">Collapse all</button></p>
      </header>
      #{outline.map { |group, pages| html_group(group, pages) }.join("\n")}
      </main>
      <script>#{SCRIPT}</script>
      </body>
      </html>
    HTML
  end

  def html_side(set)
    return 'not available' unless set.present?

    [(html_commit(set) if set.commit), ("(#{h(set.browser)})" if set.browser)].compact.join(' ')
  end

  def html_commit(set)
    code = "<code>#{h(set.short_commit)}</code>"
    link = commit_url(set)
    link ? %(<a class="commit" href="#{h(link)}" title="#{h(set.commit)}">#{code}</a>) : code
  end

  def html_pull_request
    return '' unless pull_request

    label = h(["Pull request ##{pull_request}", title].compact.join(': '))
    %(<p class="pull-request">#{pull_request_url ? %(<a href="#{h(pull_request_url)}">#{label}</a>) : label}</p>)
  end

  def html_repo_links
    links = { 'Code' => repo, 'Reports' => reports_repo }.compact.map do |label, link|
      %(<li><span>#{label}</span> <a href="#{h(link)}">#{h(link.split('/').last(2).join('/'))}</a></li>)
    end
    links.empty? ? '' : %(<ul class="repos">#{links.join}</ul>)
  end

  def anchor(*parts) = parts.join(' ').downcase.gsub(/[^a-z0-9]+/, '-')

  def html_toc_group(group, pages)
    items = pages.map do |page, variants|
      links = variants.map do |result|
        %(<a class="status #{result.status}" href="##{h(result.key)}" title="#{h(result.status)}">#{h(result.variant.split.first)}</a>)
      end
      %(<li><a href="##{anchor(group, page)}">#{h(page)}</a> <span class="variants">#{links.join(' ')}</span></li>)
    end
    %(<p class="group"><a href="##{anchor(group)}">#{h(group)}</a></p><ul>#{items.join}</ul>)
  end

  def html_group(group, pages)
    sections = pages.map do |page, variants|
      %(<section id="#{anchor(group, page)}"><h3>#{h(page)}</h3>#{variants.map { |result| html_result(result) }.join("\n")}</section>)
    end
    %(<section id="#{anchor(group)}"><h2>#{h(group)}</h2>#{sections.join("\n")}</section>)
  end

  # Collapsible, and open to begin with only where there is a change to review.
  def html_result(result)
    figures = result.images.map do |label, path|
      %(<figure><figcaption>#{h(label)}</figcaption><a href="#{h(path)}"><img loading="lazy" src="#{h(path)}" alt="#{h(label)}: #{h(result.name)}"></a></figure>)
    end
    body = figures.empty? ? '<p class="empty">No image was captured.</p>' : %(<div class="images">#{figures.join}</div>)
    badge = %(<span class="status #{result.status}">#{h([result.status, result.detail].compact.join(': '))}</span>)
    open = result.status == :changed ? ' open' : ''
    %(<details id="#{h(result.key)}"#{open}><summary>#{h(result.variant)} #{badge}</summary>#{body}</details>)
  end

  CSS = <<~CSS
    :root { color-scheme: light dark; --border: #d0d7de; --muted: #57606a; --warn: #9a6700; --link: #0969da;
            --changed: #bc4c00; --new: #1a7f37; --removed: #cf222e; --failed: #cf222e; --unchanged: #8c959f; }
    @media (prefers-color-scheme: dark) {
      :root { --border: #30363d; --muted: #8b949e; --warn: #d29922; --link: #4493f8;
              --changed: #db6d28; --new: #3fb950; --removed: #f85149; --failed: #f85149; --unchanged: #6e7681; }
    }
    * { box-sizing: border-box; }
    html { scroll-padding-top: 16px; }
    body { font: 15px/1.5 system-ui, sans-serif; margin: 0; display: grid; grid-template-columns: 300px minmax(0, 1fr); }
    .toc { position: sticky; top: 0; height: 100vh; overflow-y: auto; padding: 16px; border-right: 1px solid var(--border); font-size: 14px; }
    .toc .title { font-weight: 600; font-size: 16px; margin: 0 0 8px; }
    .toc .group { font-weight: 600; margin: 16px 0 4px; }
    .toc ul { list-style: none; margin: 0; padding: 0; }
    .toc li { display: flex; justify-content: space-between; gap: 8px; padding: 2px 0; }
    .toc a { color: inherit; text-decoration: none; }
    .toc a:hover { text-decoration: underline; }
    .toc .variants { white-space: nowrap; font-size: 12px; }
    .toc .repos { padding-bottom: 12px; border-bottom: 1px solid var(--border); font-size: 13px; }
    .toc .repos li { justify-content: flex-start; }
    .toc .repos span { color: var(--muted); min-width: 4.5em; }
    .toc .repos a, header a { color: var(--link); text-decoration: underline; }
    .pull-request { font-size: 22px; font-weight: 600; margin: 0 0 12px; }
    header .pull-request a { text-decoration: none; }
    header .pull-request a:hover { text-decoration: underline; }
    .sides { display: grid; grid-template-columns: max-content 1fr; gap: 2px 12px; margin: 8px 0; color: var(--muted); }
    .sides dt { font-weight: 600; }
    .sides dd { margin: 0; }
    .commit code { font-size: 15px; font-weight: 600; }
    main { padding: 16px 24px 48px; min-width: 0; }
    h1 { font-size: 20px; margin: 0; }
    h2 { font-size: 20px; margin: 32px 0 0; padding-bottom: 4px; border-bottom: 1px solid var(--border); }
    h3 { font-size: 16px; margin: 20px 0 8px; }
    header p { margin: 4px 0; color: var(--muted); }
    header p.pull-request { color: inherit; }
    header p.warning { color: var(--warn); }
    .legend { display: flex; flex-wrap: wrap; align-items: center; gap: 12px; }
    .legend button { font: inherit; font-size: 13px; }
    .status::before { content: ""; display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 4px; background: var(--unchanged); }
    .status.changed::before { background: var(--changed); }
    .status.new::before { background: var(--new); }
    .status.removed::before { background: var(--removed); }
    .status.failed::before { background: var(--failed); }
    .toc .status.unchanged { color: var(--muted); }
    details { border: 1px solid var(--border); border-radius: 6px; margin-bottom: 8px; }
    summary { cursor: pointer; padding: 8px 12px; font-weight: 600; }
    summary .status { font-weight: normal; color: var(--muted); margin-left: 8px; }
    details > .images, details > .empty { margin: 0; padding: 0 12px 12px; }
    .images { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 12px; }
    figure { margin: 0; }
    figcaption { color: var(--muted); font-size: 12px; text-transform: uppercase; letter-spacing: 0.04em; }
    img { max-width: 100%; height: auto; border: 1px solid var(--border); display: block; }
    @media (max-width: 800px) {
      body { display: block; }
      .toc { position: static; height: auto; border-right: 0; border-bottom: 1px solid var(--border); }
    }
  CSS

  # Following a link from the sidebar opens the block it points at, and the two
  # buttons open or close every block.
  SCRIPT = <<~JS
    function reveal() {
      const target = document.getElementById(decodeURIComponent(location.hash.slice(1)));
      if (!target) return;
      if (target.tagName === 'DETAILS') target.open = true;
      target.scrollIntoView();
    }
    window.addEventListener('hashchange', reveal);
    reveal();
    document.querySelectorAll('button[data-open]').forEach((button) => {
      button.addEventListener('click', () => {
        document.querySelectorAll('details').forEach((details) => { details.open = button.dataset.open === 'true'; });
      });
    });
  JS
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
opts.on('--repo URL', 'Repository under test, to link commits and the pull request') { |value| options[:repo] = value }
    opts.on('--reports-repo URL', 'Repository the report is published to') { |value| options[:reports_repo] = value }
    opts.on('--pull-request NUMBER', 'Pull request being compared') { |value| options[:pull_request] = value }
    opts.on('--title TEXT', 'Title of the pull request') { |value| options[:title] = value }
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

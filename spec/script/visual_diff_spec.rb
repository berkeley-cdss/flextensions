# frozen_string_literal: true

require 'spec_helper'
require 'digest'
require 'tmpdir'
require 'zlib'
require_relative '../../script/visual_diff'

RSpec.describe VisualDiff do
  let(:tmp) { Dir.mktmpdir }
  let(:output) { File.join(tmp, 'report') }
  let(:diff) { described_class.new(baseline: File.join(tmp, 'baseline'), current: File.join(tmp, 'current'), output: output) }
  let(:white) { png(10, 10, [ 255, 255, 255 ]) }

  after { FileUtils.remove_entry(tmp) }


  # Encodes a solid-color RGB image, optionally with one differently colored row.
  def png(width, height, color, stripe: nil)
    rows = Array.new(height) { |y| "\x00".b + ((y == stripe ? [ 255, 0, 0 ] : color) * width).pack('C*') }
    chunk = ->(type, data) { [ data.bytesize ].pack('N') + type + data + [ Zlib.crc32(type + data) ].pack('N') }
    "\x89PNG\r\n\x1A\n".b +
      chunk.call('IHDR', [ width, height, 8, 2, 0, 0, 0 ].pack('NNC5')) +
      chunk.call('IDAT', Zlib::Deflate.deflate(rows.join)) +
      chunk.call('IEND', '')
  end

  def write_set(side, images, browser: '159.0', failed: {})
    dir = File.join(tmp, side)
    FileUtils.mkdir_p(dir)
    snapshots = images.to_h do |key, data|
      File.binwrite(File.join(dir, "#{key}.png"), data)
      width, height = data[16, 8].unpack('NN')
      [ key, { name: "Page #{key}", file: "#{key}.png", sha256: Digest::SHA256.hexdigest(data), width: width, height: height } ]
    end
    manifest = { commit: side * 4, browser: { name: 'chrome', version: browser }, snapshots: snapshots, failed: failed }
    File.write(File.join(dir, 'metadata.json'), JSON.generate(manifest))
  end

  def statuses
    diff.results.to_h { |result| [ result.key, result.status ] }
  end


  it 'classifies new, removed, failed and unchanged snapshots without comparing pixels' do
    write_set('baseline', { 'same' => white, 'gone' => white, 'broken' => white })
    write_set('current', { 'same' => white, 'added' => white }, failed: { 'broken' => 'Page broken' })

    expect(statuses).to eq('added' => :new, 'broken' => :failed, 'gone' => :removed, 'same' => :unchanged)
    expect(diff.headline).to eq('1 new, 1 removed, 1 failed')
  end

  it 'reports every snapshot as new, with a warning, when there is no baseline' do
    write_set('current', { 'home' => white })

    expect(statuses).to eq('home' => :new)
    expect(diff.warnings).to include(/No baseline/)
  end

  it 'warns when the two sides were rendered by different browser versions' do
    write_set('baseline', { 'home' => white }, browser: '158.0')
    write_set('current', { 'home' => white }, browser: '159.0')

    expect(diff.warnings).to include(/chrome 158.0.*chrome 159.0/)
    expect(diff).not_to be_changes
  end

  it 'links the pull request, both commits and both repositories when told where they live' do
    write_set('baseline', { 'home' => white })
    write_set('current', { 'home' => white })
    linked = described_class.new(baseline: diff.baseline.dir, current: diff.current.dir, output: output,
                                 repo: 'https://example.test/org/app/', reports_repo: 'https://example.test/org/reports',
                                 pull_request: '7', title: 'Fix <things>').run
    page = File.read(File.join(output, 'index.html'))

    expect(page).to include('<a href="https://example.test/org/app/pull/7">Pull request #7: Fix &lt;things&gt;</a>',
                            'href="https://example.test/org/app/commit/baselinebaselinebaselinebaseline"',
                            '<a href="https://example.test/org/app">org/app</a>',
                            '<a href="https://example.test/org/reports">org/reports</a>')
    expect(linked.markdown).to include('[`current`](https://example.test/org/app/commit/currentcurrentcurrentcurrent)')
  end

  it 'files each snapshot under who is viewing which page, for the report outline' do
    named = lambda do |name|
      described_class::Result.new(name: name).then { |result| [ result.group, result.page, result.variant ] }
    end

    expect(named.call('Accessibility with dark theme Home page should be accessible for teacher'))
      .to eq([ 'Instructor', 'Home page', 'Dark theme' ])
    expect(named.call('Accessibility with light theme Courses page should be accessible for student'))
      .to eq([ 'Student', 'Courses page', 'Light theme' ])
    expect(named.call('Course settings shows a toast')).to eq([ 'Other', 'Course settings shows a toast', 'Default' ])
  end

  it 'reports a changed size without needing a pixel comparison' do
    write_set('baseline', { 'home' => white })
    write_set('current', { 'home' => png(10, 12, [ 255, 255, 255 ]) })

    expect(diff.results.first).to have_attributes(status: :changed, detail: 'size 10×10 → 10×12')
  end

  context 'when the image bytes differ' do
    before { skip 'ImageMagick is not installed' unless described_class.imagemagick }

    it 'reports the share of differing pixels and writes the report' do
      write_set('baseline', { 'home' => white })
      write_set('current', { 'home' => png(10, 10, [ 255, 255, 255 ], stripe: 3) })
      diff.run

      expect(diff.results.first).to have_attributes(status: :changed, pixels: 10, detail: '10.00% of pixels')
      expect(Dir.children(output)).to include('index.html', 'summary.md', 'summary.json', 'baseline', 'current', 'diff')
      expect(File.read(File.join(output, 'summary.md'))).to include('### Visual diffs: 1 changed', '| Page home | changed |')
    end

    it 'links each difference to its hosted image when given a url' do
      write_set('baseline', { 'home' => white })
      write_set('current', { 'home' => png(10, 10, [ 255, 255, 255 ], stripe: 3), 'added' => white })
      hosted = described_class.new(baseline: diff.baseline.dir, current: diff.current.dir, output: output,
                                   url: 'https://example.test/pr/1/')

      expect(hosted.markdown).to include('[10.00% of pixels](https://example.test/pr/1/diff/home.png)',
                                         '[view](https://example.test/pr/1/current/added.png)')
    end

    it 'treats differences within the threshold as unchanged' do
      write_set('baseline', { 'home' => white })
      write_set('current', { 'home' => png(10, 10, [ 255, 255, 255 ], stripe: 3) })
      tolerant = described_class.new(baseline: diff.baseline.dir, current: diff.current.dir, output: output, threshold: 0.2)

      expect(tolerant.results.first.status).to eq(:unchanged)
    end

    it 'ignores color differences too small to see' do
      write_set('baseline', { 'home' => white })
      write_set('current', { 'home' => png(10, 10, [ 254, 255, 255 ]) })

      expect(statuses).to eq('home' => :unchanged)
    end
  end
end

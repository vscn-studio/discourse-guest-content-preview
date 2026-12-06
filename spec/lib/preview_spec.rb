# frozen_string_literal: true

require_relative "../../lib/guest_content_preview/preview"

RSpec.describe GuestContentPreview::Preview do
  { 0 => "", 30 => "一二三", 50 => "一二三四五", 70 => "一二三四五六七" }.each do |percent, expected|
    it "keeps #{percent}% of the visible text across nested elements" do
      preview = described_class.new("<p>一二<strong>三四五六</strong>七八九十</p>", percent)
      expect(preview.text).to eq(expected)
      expect(Nokogiri::HTML5.fragment(preview.html).text).to eq(expected)
    end
  end

  it "keeps combining characters and multi-codepoint emoji intact" do
    expect(described_class.new("<p>é👩🏽‍🔬甲乙</p>", 50).text).to eq("é👩🏽‍🔬")
  end

  it "preserves complete links but drops a URL that would disclose a partially visible label" do
    html = '<p><a href="/ok">AB</a><a href="/CDEFGHIJ" title="hidden">CDEFGHIJ</a></p>'
    preview = described_class.new(html, 50)
    expect(preview.html).to eq('<p><a href="/ok">AB</a><a>CDE</a></p>')
  end

  it "removes trailing media and counts an image-only post in display order" do
    html = '<p><img src="/a.jpg" alt="left"><img src="/b.jpg" alt="right"></p>'
    expect(described_class.new(html, 50).html).to eq('<p><img src="/a.jpg" alt="left"></p>')
    expect(described_class.new('<img src="/only.jpg">', 50).html).to eq("")
  end

  it "removes opaque attributes, comments, and hidden subtrees before measuring" do
    html = <<~HTML
      <div data-raw="secret"><p>12&amp;45<!--secret--><i hidden>secret</i></p>
      <script>secret</script><p>67890</p><img src="/secret"></div>
    HTML
    preview = described_class.new(html, 50)
    expect(preview.text).to eq("12&45")
    expect(preview.html).not_to include("secret")
  end

  it "keeps ordinary text on either side of an unknown element" do
    preview = described_class.new("<p>AB<custom-tag>CD</custom-tag>EFGHIJ</p>", 50)
    expect(preview.html).to eq("<p>ABCDE</p>")
  end

  it "preserves encoded markup as text and separates paragraphs in the plain version" do
    preview = described_class.new("<p>&lt;tag&gt;</p>\n<p>中</p><p>123456</p>", 50)
    expect(preview.html).to include("&lt;tag&gt;")
    expect(preview.text.lines.map(&:strip).reject(&:empty?)).to eq(["<tag>", "中"])
  end

  it "handles blank and formatting-only posts" do
    expect(described_class.new(nil, 50).html).to eq("")
    expect(described_class.new("<p><br></p>", 50).html).to eq("")
  end

  it "returns an empty preview when imported HTML exceeds parser limits" do
    expect(described_class.new("<div>" * 1000 + "body" + "</div>" * 1000, 50).html).to eq("")
  end
end

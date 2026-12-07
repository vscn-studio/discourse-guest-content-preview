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

  it "keeps complete heading anchors and omits slugs derived from a truncated heading" do
    html = '<h2 id="ab"><a class="anchor" name="ab" href="#ab"></a>AB</h2>' \
      '<h3 id="cdefghij"><a class="anchor" name="cdefghij" href="#cdefghij"></a>CDEFGHIJ</h3>'
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.at_css("h2#ab a.anchor")["name"]).to eq("ab")
    expect(doc.at_css("h3").to_html).to eq("<h3>CDE</h3>")
  end

  it "removes trailing media and counts an image-only post in display order" do
    html = '<p><img src="/a.jpg" alt="left"><img src="/b.jpg" alt="right"></p>'
    expect(described_class.new(html, 50).html).to eq('<p><img src="/a.jpg" alt="left"></p>')
    expect(described_class.new('<img src="/only.jpg">', 50).html).to eq("")
  end

  it "keeps the styling and structure of cooked HTML up to the cutoff" do
    html = <<~HTML
      <div class="md-table"><table><thead><tr><th style="text-align: right">甲</th></tr></thead></table></div>
      <pre data-code-wrap="ruby"><code class="lang-ruby">乙 丙</code></pre>
      <p dir="rtl"><a href="/ok"><img class="emoji" src="/book.png" width="20" height="20" style="aspect-ratio: 20 / 20"></a>丁</p>
      <blockquote>不公开的后半部分</blockquote>
    HTML
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.at_css(".md-table table thead th")["style"]).to include("text-align")
    expect(doc.at_css('pre[data-code-wrap="ruby"] > code.lang-ruby').text).to eq("乙 丙")
    image = doc.at_css('p[dir="rtl"] > a[href="/ok"] > img.emoji[width="20"]')
    expect(image["style"]).to include("aspect-ratio")
    expect(doc.text).not_to include("公开的后半部分")
  end

  it "keeps all sources for a visible picture or player and removes trailing media" do
    html = '<picture><source srcset="/large.webp 2x"><img src="/small.jpg"></picture>' \
      '<video controls><source src="/clip.mp4" type="video/mp4"></video><p>甲乙</p>'
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.at_css("picture source")["srcset"]).to eq("/large.webp 2x")
    expect(doc.at_css("picture img")["src"]).to eq("/small.jpg")
    expect(doc.at_css("video[controls] source")["src"]).to eq("/clip.mp4")
    expect(doc.at_css("p")).to be_nil
    expect(described_class.new(html, 25).html).not_to include("clip.mp4")
  end

  it "preserves the aspect ratio and sandbox on a visible, site-approved video embed" do
    stub_const("Oneboxer", double(allowed_iframe_origins: ["https://media.example"]))
    stub_const("Onebox", Module.new)
    stub_const("Onebox::Engine", double(origins_to_regexes: [%r{\Ahttps://media\.example/}]))
    html = '<div class="video" style="--aspect-ratio: 16/9"><iframe sandbox="allow-scripts" src="https://media.example/embed/1"></iframe></div>' \
      '<p>ABC</p><iframe src="https://other.example/embed/2"></iframe>'
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.at_css(".video")["style"]).to include("--aspect-ratio:16/9;")
    expect(doc.at_css(".video iframe")["sandbox"]).to eq("allow-scripts")
    expect(doc.at_css("p").text).to eq("A")
    expect(described_class.new(html, 100).html).not_to include("other.example")
  end

  it "keeps Discourse's upload player and lazy video thumbnail as complete media items" do
    html = <<~HTML
      <div class="video-placeholder-container" data-video-src="/clip.mp4" data-thumbnail-src="/poster.jpg"></div>
      <div class="youtube-onebox lazy-video-container" data-provider-name="youtube" data-video-id="sample">
        <a href="https://www.youtube.com/watch?v=sample"><img src="/thumbnail.jpg"></a>
      </div>
      <p>甲乙</p>
    HTML
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.at_css(".video-placeholder-container")["data-video-src"]).to eq("/clip.mp4")
    expect(doc.at_css(".video-placeholder-container")["data-thumbnail-src"]).to eq("/poster.jpg")
    expect(doc.at_css('.lazy-video-container[data-provider-name="youtube"][data-video-id="sample"] a img')["src"]).to eq("/thumbnail.jpg")
    expect(doc.at_css("p")).to be_nil
    expect(described_class.new(html, 25).html).not_to include("sample", "thumbnail.jpg")
  end

  it "keeps a lightbox link and its native filename and dimensions at the cutoff" do
    html = <<~HTML
      <div class="lightbox-wrapper"><a class="lightbox" href="/full.png" data-download-href="/download">
        <img src="/thumb.png"><div class="meta"><span class="filename">春天</span><span class="informations">800×600</span></div>
      </a></div>
      <p>甲乙丙丁</p>
    HTML
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 20).html)
    expect(doc.at_css('.lightbox[href="/full.png"]')["data-download-href"]).to eq("/download")
    expect(doc.at_css(".lightbox .meta").text).to eq("春天800×600")
    expect(doc.at_css("p")).to be_nil
  end

  it "removes opaque attributes, comments, and hidden subtrees before measuring" do
    html = <<~HTML
      <div data-raw="secret"><span style="display: none">secret</span><p>12&amp;45<!--secret--><i hidden>secret</i></p>
      <script>secret</script><p>67890</p><img src="/secret"></div>
    HTML
    preview = described_class.new(html, 50)
    expect(preview.text).to eq("12&45")
    expect(preview.html).not_to include("secret")
  end

  it "preserves the state of visible checklist items" do
    html = '<ul><li><input type="checkbox" checked>A</li><li><input type="checkbox">B</li></ul>'
    doc = Nokogiri::HTML5.fragment(described_class.new(html, 50).html)
    expect(doc.css("li").map(&:text)).to eq(["A"])
    expect(doc.at_css('input[type="checkbox"][checked][disabled]')).not_to be_nil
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

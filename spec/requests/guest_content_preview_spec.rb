# frozen_string_literal: true

RSpec.describe "Guest post previews", type: :request do
  fab!(:author, :user)
  fab!(:reader, :user)
  fab!(:category)
  fab!(:topic) { Fabricate(:topic, user: author, category: category) }
  fab!(:op) { Fabricate(:post, topic: topic, user: author, raw: "abcdefghij", cooked: "<p>abcdefghij</p>") }
  fab!(:reply) { Fabricate(:post, topic: topic, user: reader, raw: "ABCDEFGHIJ", cooked: "<p>ABCDEFGHIJ</p>") }

  before do
    SiteSetting.guest_content_preview_enabled = true
    SiteSetting.guest_content_preview_percent = 50
    SiteSetting.guest_content_preview_visible_replies = 0
  end

  def stream
    get "#{topic.relative_url}.json", params: { include_raw: true }
    expect(response).to have_http_status(:ok)
    response.parsed_body.fetch("post_stream").fetch("posts")
  end

  it "previews the opening post and omits hidden replies from both the page and stream IDs" do
    posts = stream
    expect(posts.pluck("id")).to eq([op.id])
    expect(response.parsed_body.dig("post_stream", "stream")).to eq([op.id])
    expect(response.parsed_body.fetch("guest_content_preview_replies_login_url")).to start_with("/login?")
    first = posts.first
    expect(first["raw"]).to eq("abcde")
    expect(first["cooked"]).to include("abcde", "guest-content-preview-footer")
    expect(response.body).not_to include("fghij", "ABCDE")
    expect(op.reload.cooked).to eq("<p>abcdefghij</p>")
  end

  it "keeps the reply limit independent of the opening post percentage" do
    [0, 30, 70, 100].each do |percent|
      SiteSetting.guest_content_preview_percent = percent
      post = stream.first
      expect(response.parsed_body.dig("post_stream", "stream")).to eq([op.id])
      expect(post["raw"]).to eq("abcdefghij".first(percent / 10))
      doc = Nokogiri::HTML5.fragment(post["cooked"])
      expect(doc.at_css(".guest-content-preview-fade").present?).to eq(percent.between?(1, 99))
      footer = doc.at_css(".guest-content-preview-footer")
      if percent < 100
        button = footer.at_css("a.btn.btn-default")
        expect(button.text).to eq(I18n.t("guest_content_preview.log_in"))
        expect(footer.text.strip).to eq(button.text)
      else
        expect(footer).to be_nil
      end
    end
  end

  it "shows the first N complete public replies across page, batch, and individual reads" do
    reply.trash!
    one = Fabricate(:post, topic: topic, cooked: '<p dir="rtl"><strong>第一条可见回复</strong></p>')
    two = Fabricate(:post, topic: topic, raw: "最后一条回复", cooked: "<p>最后一条回复</p>")
    SiteSetting.guest_content_preview_visible_replies = 1

    expect(stream.map { |p| [p["id"], p["raw"]] }).to eq([[op.id, "abcde"], [one.id, one.raw]])
    expect(response.parsed_body.dig("post_stream", "posts", 1, "cooked")).to eq(one.cooked)
    get "/t/#{topic.id}/posts.json", params: { post_ids: [two.id, one.id] }
    expect(response.parsed_body.dig("post_stream", "posts").pluck("id")).to eq([one.id])
    get "/posts/#{two.id}.json"
    expect(response.parsed_body.fetch("raw")).to eq("")
    expect(response.parsed_body.fetch("cooked")).to include("guest-content-preview-footer")
    [
      ["/posts/#{two.id}/raw", {}],
      ["/raw/#{topic.id}/#{two.post_number}", {}],
      ["/posts/#{two.id}/cooked.json", {}],
      ["/posts/#{two.id}/expand-embed.json", {}],
      ["/t/#{topic.id}/excerpts.json", { post_ids: [two.id] }],
      ["#{topic.relative_url}.rss", {}],
    ].each do |path, params|
      get path, params: params
      expect(response).to have_http_status(:ok), path
      expect(response.body).not_to include("最后一条"), path
    end

    SiteSetting.guest_content_preview_visible_replies = -1
    expect(stream.pluck("raw")).to eq(["abcde", one.raw, two.raw])
    expect(response.parsed_body).not_to have_key("guest_content_preview_replies_login_url")
  end

  it "serves the same cutoff from individual, batch, excerpt, raw and feed routes" do
    paths = [
      ["/posts/#{op.id}.json", {}],
      ["/posts/#{op.id}/cooked.json", {}],
      ["/posts/#{op.id}/expand-embed.json", {}],
      ["/t/#{topic.id}/posts.json", { post_ids: [op.id], include_raw: true }],
      ["/t/#{topic.id}/excerpts.json", { post_ids: [op.id] }],
      ["/posts/#{op.id}/raw", {}],
      ["/raw/#{topic.id}/1", {}],
      ["/raw/#{topic.id}", {}],
      ["#{topic.relative_url}.rss", {}],
    ]
    paths.each do |path, params|
      get path, params: params
      expect(response).to have_http_status(:ok), path
      expect(response.body).to include("abcde"), path
      expect(response.body).not_to include("fghij"), path
    end
  end

  it "preserves the topic heading, canonical URL and list layout" do
    topic.update_column(:excerpt, "abcdefghij")
    get topic.relative_url, headers: { "HTTP_USER_AGENT" => "Mozilla/5.0 Chrome/120.0" }
    expect(response).to have_http_status(:ok)
    doc = Nokogiri::HTML5(response.body)
    expect(doc.at_css("#topic-title h1").text).to include(topic.title)
    expect(doc.at_css('link[rel="canonical"]')["href"]).to end_with(topic.relative_url)
    link = URI(doc.at_css("#post_1 .post .guest-content-preview-footer a")["href"])
    expect(doc.at_css("#post_1 .post > p").text).to eq("abcde")
    expect(doc.at_css("#post_2")).to be_nil
    expect(doc.css(".guest-content-preview-footer a").map(&:text)).to include(I18n.t("js.guest_content_preview.log_in_replies"))
    expect(link.path).to eq("/login")
    expect(Rack::Utils.parse_query(link.query)["redirect"]).to eq(op.url)
    expect(response.body).not_to include("fghij", "FGHIJ")
    get "/latest.json"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(topic.title)
    expect(response.body).not_to include("guest-content-preview-footer")
  end

  it "limits similar-topic blurbs to the guest's share of a short first post" do
    SiteSetting.minimum_topics_similar = 0
    SiteSetting.min_title_similar_length = 5
    with_search_indexer_enabled { Jobs::ReindexSearch.new.rebuild_posts }
    path = "/topics/similar_to.json"
    params = { title: topic.title }

    get path, params: params
    expect(response).to have_http_status(:ok)
    result = response.parsed_body.fetch("similar_topics").find { |row| row["topic_id"] == topic.id }
    expect(result.fetch("blurb")).to include("abcde")
    expect(response.body).not_to include("fghij")

    SiteSetting.guest_content_preview_excluded_topics = topic.id.to_s
    get path, params: params
    expect(response.body).to include("abcdefghij")

    SiteSetting.guest_content_preview_excluded_topics = ""
    sign_in(reader)
    get path, params: params
    expect(response.body).to include("abcdefghij")
  end

  it "uses full bodies for a signed-in reader and when the plugin is disabled" do
    sign_in(reader)
    expect(stream.map { |post| post["cooked"] }).to eq([op.cooked, reply.cooked])
    get "/raw/#{topic.id}/1"
    expect(response.body).to eq(op.raw)
    sign_out
    SiteSetting.guest_content_preview_enabled = false
    expect(stream.pluck("cooked")).to eq([op.cooked, reply.cooked])
  end

  it "exempts an entire topic or a category, and only the matching author's posts for groups" do
    SiteSetting.guest_content_preview_excluded_topics = topic.id.to_s
    expect(stream.map { |post| post["raw"] }).to eq([op.raw, reply.raw])
    SiteSetting.guest_content_preview_excluded_topics = ""
    SiteSetting.guest_content_preview_excluded_categories = category.id.to_s
    expect(stream.map { |post| post["raw"] }).to eq([op.raw, reply.raw])
    SiteSetting.guest_content_preview_excluded_categories = ""
    group = Fabricate(:group)
    group.add(author)
    SiteSetting.guest_content_preview_excluded_author_groups = group.id.to_s
    extra = Fabricate(:post, topic: topic, user: author)
    expect(stream.pluck("raw")).to eq([op.raw, extra.raw])
  end

  it "respects Discourse visibility even for an exempt topic" do
    private_topic = Fabricate(:private_message_topic)
    private_post = Fabricate(:post, topic: private_topic, raw: "private-message-body")
    SiteSetting.guest_content_preview_excluded_topics = private_topic.id.to_s
    get "/posts/#{private_post.id}.json"
    expect(response.status).to be_in([403, 404])
    expect(response.body).not_to include("private-message-body")
  end

  it "uses the original banner HTML for broadcasts, guest preloads and the shared banner cache" do
    html = <<~HTML.chomp
      <p><a href="/guidelines"><img class="emoji" width="20" style="aspect-ratio: 20 / 20" src="/book.png"> 社区准则</a>
      <a href="/t/topic/503">致新用户的一封信</a> <a href="/more">更多内容</a></p>
    HTML
    op.update_column(:cooked, html)
    topic.make_banner!(author)
    expect(topic.banner).to eq(html: html, key: topic.id, url: topic.url)
    ApplicationLayoutPreloader.banner_json_cache.clear
    GuestContentPreview::TemplateRendering.with_policy(double) do
      expect(topic.banner(Guardian.new)).to include(html: html)
    end
    get "/site/banner.json"
    expect(response.parsed_body.fetch("html")).to eq(html)
    sign_in(reader)
    get "/site/banner.json"
    expect(response.parsed_body.fetch("html")).to eq(html)
  ensure
    ApplicationLayoutPreloader.banner_json_cache.clear
  end

  it "keeps the complete guidelines on the standalone page" do
    SiteSetting.guidelines_topic_id = topic.id
    get "/guidelines"
    expect(response).to have_http_status(:ok)
    body = Nokogiri::HTML5(response.body).at_css('[itemprop="mainContentOfPage"]')
    expect(body.at_css("p").text).to eq(op.raw)
    expect(body.at_css(".guest-content-preview-footer")).to be_nil
  end

  it "localizes the plugin name, description and setting names even when previews are disabled" do
    SiteSetting.guest_content_preview_enabled = false
    plugin = Discourse.plugins.find { |p| p.name == "discourse-guest-content-preview" }
    I18n.with_locale(:zh_CN) do
      expect(plugin.humanized_name).to eq("访客正文预览")
      expect(plugin.metadata.about).to include("完整回复")
      expect(SiteSetting.humanized_names(:guest_content_preview_visible_replies)).to eq("公开回复条数")
    end
    I18n.with_locale(:en) do
      expect(SiteSetting.humanized_names(:guest_content_preview_visible_replies)).to eq("Number of visible replies")
    end
  end

  it "does not expose revision diffs for a previewed post" do
    SiteSetting.edit_history_visible_to_public = true
    op.revise(author, { raw: "firstpartSECONDPART" }, force_new_version: true)
    get "/posts/#{op.id}/revisions/latest.json"
    expect(response.status).to be_in([403, 404])
    expect(response.body).not_to include("SECONDPART")
    get "/raw/#{topic.id}/1", params: { revision: 2 }
    expect(response.status).to be_in([403, 404])
  end

  it "varies full HTML by trusted source and leaves crawler JSON at the guest cutoff" do
    bot = { "HTTP_USER_AGENT" => "Mozilla/5.0 (compatible; Googlebot/2.1)" }
    SiteSetting.guest_content_preview_crawler_ip_ranges = "192.0.2.0/24"
    get topic.relative_url, headers: bot, env: { "REMOTE_ADDR" => "192.0.2.11" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("abcdefghij", "ABCDEFGHIJ", 'itemprop="isAccessibleForFree"')
    expect(response.headers["Cache-Control"]).to include("no-store")
    get topic.relative_url, headers: bot, env: { "REMOTE_ADDR" => "198.51.100.14" }
    expect(response.body).to include("abcde", "guest-content-preview-footer")
    expect(response.body).not_to include("fghij")
    get "#{topic.relative_url}.json", headers: bot, env: { "REMOTE_ADDR" => "192.0.2.11" }
    expect(response.body).not_to include("fghij")
  end
end

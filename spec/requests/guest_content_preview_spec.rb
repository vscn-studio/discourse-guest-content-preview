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
  end

  def stream
    get "#{topic.relative_url}.json", params: { include_raw: true }
    expect(response).to have_http_status(:ok)
    response.parsed_body.fetch("post_stream").fetch("posts")
  end

  it "previews the first post and each reply independently, including raw fields" do
    first, second = stream
    expect(first["raw"]).to eq("abcde")
    expect(second["raw"]).to eq("ABCDE")
    expect(first["cooked"]).to include("abcde", "guest-content-preview-footer")
    expect(response.body).not_to include("fghij", "FGHIJ")
    expect(op.reload.cooked).to eq("<p>abcdefghij</p>")
  end

  it "honors ratio changes, including no public body and completely public posts" do
    [0, 30, 70, 100].each do |percent|
      SiteSetting.guest_content_preview_percent = percent
      post = stream.first
      expect(post["raw"]).to eq("abcdefghij".first(percent / 10))
      expect(post["cooked"].include?("guest-content-preview-footer")).to eq(percent < 100)
    end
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
    expect(stream.first["cooked"]).to eq(op.cooked)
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
    expect(stream.map { |post| post["raw"] }).to eq([op.raw, "ABCDE"])
  end

  it "respects Discourse visibility even for an exempt topic" do
    private_topic = Fabricate(:private_message_topic)
    private_post = Fabricate(:post, topic: private_topic, raw: "private-message-body")
    SiteSetting.guest_content_preview_excluded_topics = private_topic.id.to_s
    get "/posts/#{private_post.id}.json"
    expect(response.status).to be_in([403, 404])
    expect(response.body).not_to include("private-message-body")
  end

  it "serves banner previews and full member banners independently of the preloader cache" do
    topic.make_banner!(author)
    expect(topic.banner).to include(html: "", guest_content_preview_refresh: true)
    sign_in(reader)
    get "/site/banner.json"
    expect(response.parsed_body["html"]).to include("abcdefghij")
    sign_out
    get "/site/banner.json"
    expect(response.parsed_body["html"]).to include("abcde")
    expect(response.parsed_body["html"]).not_to include("fghij", "guest-content-preview-footer")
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
    expect(response.body).to include("abcdefghij", 'itemprop="isAccessibleForFree"')
    expect(response.headers["Cache-Control"]).to include("no-store")
    get topic.relative_url, headers: bot, env: { "REMOTE_ADDR" => "198.51.100.14" }
    expect(response.body).to include("abcde", "guest-content-preview-footer")
    expect(response.body).not_to include("fghij")
    get "#{topic.relative_url}.json", headers: bot, env: { "REMOTE_ADDR" => "192.0.2.11" }
    expect(response.body).not_to include("fghij")
  end
end

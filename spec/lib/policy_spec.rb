# frozen_string_literal: true

require "action_controller/railtie"
require "action_dispatch/middleware/remote_ip"
require_relative "../../lib/guest_content_preview/preview"
require_relative "../../lib/guest_content_preview/policy"
require_relative "../../lib/guest_content_preview/presentation"

RSpec.describe GuestContentPreview::Policy do
  let(:settings) do
    double(
      guest_content_preview_enabled: true,
      guest_content_preview_percent: 50,
      guest_content_preview_visible_replies: 0,
      guest_content_preview_excluded_categories_map: [4],
      guest_content_preview_excluded_author_groups_map: [],
      guest_content_preview_excluded_topics: "29|31",
      guest_content_preview_excluded_categories: "4",
      guest_content_preview_excluded_author_groups: "",
      guest_content_preview_crawler_ip_ranges: "192.0.2.0/24|2001:db8:1::/48",
    )
  end

  before do
    stub_const("SiteSetting", settings)
    stub_const("CrawlerDetection", double(allow_crawler?: true))
    stub_const("Post", double(types: { regular: 1, small_action: 3 }))
    config = Struct.new(:trusted_proxies).new([IPAddr.new("10.0.0.0/8")])
    allow(Rails).to receive(:application).and_return(double(config: double(action_dispatch: config)))
  end

  def request(ip: "198.51.100.1", agent: "Googlebot/2.1", forwarded: nil, format: :html)
    env = Rack::MockRequest.env_for("/t/example/1", "REMOTE_ADDR" => ip, "HTTP_USER_AGENT" => agent)
    env["HTTP_X_FORWARDED_FOR"] = forwarded if forwarded
    req = ActionDispatch::Request.new(env)
    req.path_parameters = { controller: "topics", action: "show" }
    req.format = format
    req
  end

  def policy_for(req)
    described_class.for(double(anonymous?: true, request: req))
  end

  def post(topic_id: 11, category_id: 1, user_id: 7, number: 1, type: 1)
    double(topic_id: topic_id, topic: double(category_id: category_id), user_id: user_id, post_number: number, post_type: type)
  end

  it "uses normal responses for members, disabled previews, or when both controls show everything" do
    expect(described_class.for(double(anonymous?: false))).to be_nil
    allow(settings).to receive(:guest_content_preview_percent).and_return(100)
    policy = policy_for(request)
    expect(policy.restricted?(post)).to be(false)
    expect(policy.restricted?(post(number: 2))).to be(true)
    allow(settings).to receive(:guest_content_preview_visible_replies).and_return(-1)
    expect(policy_for(request)).to be_nil
    allow(settings).to receive(:guest_content_preview_enabled).and_return(false)
    allow(settings).to receive(:guest_content_preview_percent).and_return(30)
    expect(policy_for(request)).to be_nil
  end

  it "evaluates category and topic exemptions before author membership" do
    allow(settings).to receive(:guest_content_preview_excluded_author_groups_map).and_return([13])
    author = double
    allow(author).to receive(:in_any_groups?).with([13]).and_return(true)
    users = double
    stub_const("User", users)
    expect(users).to receive(:find_by).with(id: 7).once.and_return(author)
    allow(users).to receive(:find_by).with(id: 8).and_return(nil)
    policy = policy_for(request)
    expect(policy.restricted?(post(topic_id: 31, user_id: 9))).to be(false)
    expect(policy.restricted?(post(category_id: 4, user_id: 9))).to be(false)
    expect(policy.restricted?(post)).to be(false)
    expect(policy.restricted?(post(number: 2))).to be(false)
    expect(policy.restricted?(post(user_id: 8, number: 3))).to be(true)
  end

  it "hides reply bodies without reading them and leaves status changes alone" do
    reply = post(number: 8)
    policy = policy_for(request)
    expect(policy.restricted?(reply)).to be(true)
    expect(policy.preview(reply) { raise "read a hidden reply" }.html).to be_empty
    expect(policy.restricted?(post(number: 5, type: 3))).to be(false)

    allow(settings).to receive(:guest_content_preview_visible_replies).and_return(-1)
    expect(policy_for(request).restricted?(reply)).to be(false)
  end

  it "requires a matching user agent and a trusted source for full HTML" do
    expect(policy_for(request(ip: "192.0.2.11")).full_crawler_page?).to be(true)
    expect(policy_for(request(ip: "2001:db8:1::aa")).full_crawler_page?).to be(true)
    expect(policy_for(request(ip: "192.0.2.11", agent: "Mozilla/5.0")).full_crawler_page?).to be(false)
    expect(policy_for(request(forwarded: "192.0.2.11")).full_crawler_page?).to be(false)
    expect(policy_for(request(ip: "10.1.2.3", forwarded: "192.0.2.11")).full_crawler_page?).to be(true)
    expect(policy_for(request(ip: "192.0.2.11", format: :json)).full_crawler_page?).to be(false)
  end

  it "respects crawler blocks, empty ranges, and invalid addresses" do
    allow(settings).to receive(:guest_content_preview_crawler_ip_ranges).and_return("bad-prefix", "")
    2.times { expect(policy_for(request(ip: "192.0.2.11")).full_crawler_page?).to be(false) }
    allow(settings).to receive(:guest_content_preview_crawler_ip_ranges).and_return("192.0.2.0/24")
    allow(CrawlerDetection).to receive(:allow_crawler?).and_return(false)
    expect(policy_for(request(ip: "192.0.2.11")).full_crawler_page?).to be(false)
  end

  it "partitions the anonymous cache by trusted source and current preview settings" do
    regular = request.env
    original = described_class.cache_segment(regular)
    expect(described_class.cache_segment(request(ip: "192.0.2.11").env)).not_to eq(original)
    allow(settings).to receive(:guest_content_preview_visible_replies).and_return(2)
    with_replies = described_class.cache_segment(regular)
    expect(with_replies).not_to eq(original)
    allow(settings).to receive(:guest_content_preview_percent).and_return(30)
    expect(described_class.cache_segment(regular)).not_to eq(with_replies)
  end

  it "restores template state after nested renders and exceptions" do
    rendering = GuestContentPreview::TemplateRendering
    policy = policy_for(request)
    rendering.with_policy(policy) do
      expect { rendering.with_policy(nil) { raise ArgumentError } }.to raise_error(ArgumentError)
      expect(rendering.policy).to equal(policy)
      expect(Thread.new { rendering.policy }.value).to be_nil
    end
    expect(rendering.policy).to be_nil
  end

  it "lets core read the original banner even while rendering a limited topic" do
    html = <<~HTML.chomp
      <p><a href="/guidelines"><img class="emoji" width="20" height="20" src="/book.png"> 社区准则</a>
      <a href="/t/topic/503"><img src="/envelope.png"> 致新用户的一封信</a>
      <a href="/more"><img src="/play.png"> 更多内容</a></p>
    HTML
    post_class = Class.new(Struct.new(:cooked)) { prepend GuestContentPreview::TemplatePost }
    banner_topic = Class.new(Struct.new(:first_post)) do
      def banner(_guardian = nil)
        { html: first_post.cooked }
      end
      prepend GuestContentPreview::TemplateTopic
    end
    topic = banner_topic.new(post_class.new(html))
    rendering = GuestContentPreview::TemplateRendering
    policy = policy_for(request)
    rendering.with_policy(policy) do
      expect(topic.banner.fetch(:html)).to eq(html)
      expect(topic.banner(double).fetch(:html)).to eq(html)
      expect(rendering.policy).to equal(policy)
    end
  end

  it "links to the login route under the base path with a site-relative return destination" do
    stub_const("Discourse", double(base_path: "/forum"))
    policy = policy_for(request)
    url = URI(policy.login_url("/forum/t/example/23/4"))
    expect(url.path).to eq("/forum/login")
    expect(Rack::Utils.parse_query(url.query)).to eq("redirect" => "/t/example/23/4")
  end

  it "reads the original raw when selecting a translation inside a guest template" do
    stub_const("ContentLocalization", Class.new do
      def self.show_translated_post?(post, _scope)
        post.raw.present?
      end
    end)
    post_class = Struct.new(:topic_id, :topic, :user_id, :raw, :cooked, :get_localization, :hidden, :post_number) do
      prepend GuestContentPreview::TemplatePost
    end
    translation = Struct.new(:cooked).new("<p>1234567890</p>")
    post = post_class.new(11, double(category_id: 1), 7, "abcdefghij", "<p>abcdefghij</p>", translation, false, 1)
    policy = policy_for(request)

    GuestContentPreview::TemplateRendering.with_policy(policy) do
      expect(post.raw).to eq("12345")
      post.get_localization = nil
      expect(post.raw).to eq("abcde")
    end
    expect(post.raw).to eq("abcdefghij")
  end
end

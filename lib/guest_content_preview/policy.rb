# frozen_string_literal: true

require "digest"
require "erb"
require "ipaddr"
require "set"

module GuestContentPreview
  class Policy
    REQUEST_KEY = "discourse.guest_content_preview.policy"
    CRAWLER = /\b(?:Googlebot|bingbot|Baiduspider|YandexBot)\b/i

    def self.for(guardian)
      return unless guardian&.anonymous? && guardian.request && SiteSetting.guest_content_preview_enabled
      return if SiteSetting.guest_content_preview_percent == 100 &&
        SiteSetting.guest_content_preview_visible_replies == -1

      guardian.request.env[REQUEST_KEY] ||= new(guardian)
    end

    def self.trusted_crawler?(request)
      ranges = SiteSetting.guest_content_preview_crawler_ip_ranges
      return false if ranges.empty? || !CRAWLER.match?(request.user_agent.to_s)
      return false unless CrawlerDetection.allow_crawler?(request.user_agent)

      peer = request.get_header("REMOTE_ADDR").to_s
      proxies = Rails.application.config.action_dispatch.trusted_proxies.presence ||
        ActionDispatch::RemoteIp::TRUSTED_PROXIES
      address = if proxies.any? { |proxy| proxy === peer }
        ActionDispatch::RemoteIp::GetIp.new(request, true, proxies).to_s
      else
        peer
      end
      address = IPAddr.new(address)
      ranges.split("|").any? do |range|
        IPAddr.new(range.strip).include?(address)
      rescue IPAddr::Error
        false
      end
    rescue IPAddr::Error, ActionDispatch::RemoteIp::IpSpoofAttackError
      false
    end

    def self.cache_segment(env)
      config = [
        SiteSetting.guest_content_preview_percent,
        SiteSetting.guest_content_preview_visible_replies,
        SiteSetting.guest_content_preview_excluded_categories,
        SiteSetting.guest_content_preview_excluded_author_groups,
        SiteSetting.guest_content_preview_excluded_topics,
        SiteSetting.guest_content_preview_crawler_ip_ranges,
      ]
      crawler = trusted_crawler?(ActionDispatch::Request.new(env))
      "#{Digest::SHA256.hexdigest(config.join(':'))[0, 16]}-#{crawler ? 1 : 0}"
    end

    def initialize(guardian)
      @guardian = guardian
      @request = guardian.request
      @percent = SiteSetting.guest_content_preview_percent
      @visible_replies = SiteSetting.guest_content_preview_visible_replies
      @categories = SiteSetting.guest_content_preview_excluded_categories_map
      @groups = SiteSetting.guest_content_preview_excluded_author_groups_map
      @topics = SiteSetting.guest_content_preview_excluded_topics.split("|").map(&:to_i).to_set
      @authors = {}
      @previews = {}
      @reply_cutoffs = {}
      @replies_hidden = {}
    end

    def full_crawler_page?
      return @full_crawler_page if defined?(@full_crawler_page)
      route = @request.path_parameters
      @full_crawler_page = @request.get? && route[:controller] == "topics" && route[:action] == "show" &&
        @request.format.html? && self.class.trusted_crawler?(@request)
    end

    def topic_excluded?(topic_id)
      @topics.include?(topic_id) || (@categories.any? && @categories.include?(yield))
    end

    def restricted?(post, &category)
      category_id = category || -> { post.topic&.category_id }
      return false if topic_excluded?(post.topic_id, &category_id)
      if post.post_number == 1
        return false if @percent == 100
      else
        return false unless post.post_type == Post.types[:regular]
        cutoff = reply_cutoff(post.topic_id)
        return false unless cutoff && post.post_number > cutoff
      end
      restrict_author?(post.user_id)
    end

    def visible_posts(scope, topic)
      return scope if full_crawler_page? || topic_excluded?(topic.id) { topic.category_id }
      cutoff = reply_cutoff(topic.id)
      return scope unless cutoff

      visible = scope.where(post_number: ..cutoff).or(scope.where.not(post_type: Post.types[:regular]))
      return visible if @groups.empty?
      return scope if @groups.intersect?(Group::AUTO_GROUPS.values_at(:everyone, :logged_in_users))

      members = GroupUser.where(group_id: @groups).select(:user_id)
      visible = visible.or(scope.where(user_id: members))
      # Discourse also grants the system user implicit membership in some automatic groups.
      unless restrict_author?(Discourse::SYSTEM_USER_ID)
        visible = visible.or(scope.where(user_id: Discourse::SYSTEM_USER_ID))
      end
      visible
    end

    def replies_hidden?(topic)
      return @replies_hidden[topic.id] if @replies_hidden.key?(topic.id)
      replies = topic.posts.where(post_type: Post.types[:regular], hidden: false, post_number: 2..)
      visible = visible_posts(replies, topic)
      @replies_hidden[topic.id] = !visible.equal?(replies) && replies.where.not(id: visible.select(:id)).exists?
    end

    def restrict_author?(author_id)
      return true if @groups.empty?

      unless @authors.key?(author_id)
        @authors[author_id] = User.find_by(id: author_id)&.in_any_groups?(@groups)
      end
      !@authors[author_id]
    end

    def preview(post)
      return empty_preview unless post.post_number == 1 && @percent.positive?
      cooked = block_given? ? yield : source(post)
      @previews[cooked] ||= Preview.new(cooked, @percent)
    end

    def source(post)
      if defined?(::ContentLocalization)
        # Core checks post.raw when choosing a translation, even in RSS and raw views.
        localized = TemplateRendering.with_policy(nil) do
          post.get_localization if ContentLocalization.show_translated_post?(post, @guardian)
        end
        return localized.cooked if localized&.cooked
      end
      post[:cooked]
    end

    def topic_excerpt(topic, original)
      return original if original.blank? || full_crawler_page? || @percent == 100
      return original if topic_excluded?(topic.id) { topic.category_id }
      post = topic.first_post
      return "" if !post || post.hidden
      return original unless restrict_author?(post.user_id)
      visible = Post.excerpt(
        preview(post).html,
        SiteSetting.topic_excerpt_maxlength,
        strip_links: true,
        strip_images: true,
      )
      # Keep a shorter, already-public core list excerpt exactly as rendered.
      visible.start_with?(original) ? original : visible
    end

    def body(post)
      return source(post) if full_crawler_page?

      html = preview(post).html
      key = post.post_number == 1 ? "log_in" : "log_in_reply"
      html + login_footer(post.relative_url, "guest_content_preview.#{key}", fade: !html.empty?)
    end

    def login_url(relative_url)
      # The login controller adds the site's base path back to the redirect.
      destination = relative_url.delete_prefix(Discourse.base_path)
      "#{Discourse.base_path}/login?redirect=#{ERB::Util.url_encode(destination)}"
    end

    def login_footer(relative_url, translation, fade: false)
      href = ERB::Util.html_escape(login_url(relative_url))
      label = ERB::Util.html_escape(I18n.t(translation))
      classes = fade ? "guest-content-preview-footer guest-content-preview-fade" : "guest-content-preview-footer"
      <<~HTML.chomp
        <div class="#{classes}" data-nosnippet>
          <a class="btn btn-default raw-link" href="#{href}" rel="nofollow noreferrer">#{label}</a>
        </div>
      HTML
    end

    private

    def empty_preview
      @empty_preview ||= Preview.new("", 0)
    end

    # Use the Nth public reply, so deleted posts, whispers and status changes
    # never take up a slot. A missing Nth reply means all current replies fit.
    def reply_cutoff(topic_id)
      return if @visible_replies == -1
      return 1 if @visible_replies.zero?
      return @reply_cutoffs[topic_id] if @reply_cutoffs.key?(topic_id)

      replies = Post.where(topic_id: topic_id, post_type: Post.types[:regular], hidden: false, post_number: 2..)
      @reply_cutoffs[topic_id] = replies.order(:post_number).offset(@visible_replies - 1).pick(:post_number)
    end
  end
end

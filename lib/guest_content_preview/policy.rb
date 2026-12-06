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
      return if SiteSetting.guest_content_preview_percent == 100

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
      @categories = SiteSetting.guest_content_preview_excluded_categories_map
      @groups = SiteSetting.guest_content_preview_excluded_author_groups_map
      @topics = SiteSetting.guest_content_preview_excluded_topics.split("|").map(&:to_i).to_set
      @authors = {}
      @previews = {}
    end

    def full_crawler_page?
      return @full_crawler_page if defined?(@full_crawler_page)
      route = @request.path_parameters
      @full_crawler_page = @request.get? && route[:controller] == "topics" && route[:action] == "show" &&
        @request.format.html? && self.class.trusted_crawler?(@request)
    end

    def restricted?(post)
      restrict_body?(post.topic_id, post.user_id) { post.topic&.category_id }
    end

    def topic_excluded?(topic_id)
      @topics.include?(topic_id) || (@categories.any? && @categories.include?(yield))
    end

    def restrict_body?(topic_id, author_id, &category)
      return false if topic_excluded?(topic_id, &category)
      restrict_author?(author_id)
    end

    def restrict_author?(author_id)
      return true if @groups.empty?

      unless @authors.key?(author_id)
        @authors[author_id] = User.find_by(id: author_id)&.in_any_groups?(@groups)
      end
      !@authors[author_id]
    end

    def preview(cooked)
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
      return original if original.blank? || full_crawler_page?
      return original if topic_excluded?(topic.id) { topic.category_id }
      post = topic.first_post
      return "" if !post || post.hidden
      return original unless restrict_author?(post.user_id)
      visible = Post.excerpt(
        preview(source(post)).html,
        SiteSetting.topic_excerpt_maxlength,
        strip_links: true,
        strip_images: true,
      )
      # Keep a shorter, already-public core list excerpt exactly as rendered.
      visible.start_with?(original) ? original : visible
    end

    def body(cooked, post)
      classes = "guest-content-preview-body guest-content-preview-post-#{post.id.to_i}"
      if full_crawler_page?
        return %(<div class="#{classes}">#{cooked}</div>)
      end

      href = "#{Discourse.base_path}/login?redirect=#{ERB::Util.url_encode(post.url)}"
      label = ERB::Util.html_escape(I18n.t("guest_content_preview.log_in"))
      footer = %(<div class="guest-content-preview-footer" data-nosnippet><a class="raw-link" href="#{ERB::Util.html_escape(href)}" rel="nofollow noreferrer">#{label}</a></div>)
      %(<div class="#{classes} guest-content-preview-teaser">#{preview(cooked).html}</div>#{footer})
    end
  end
end

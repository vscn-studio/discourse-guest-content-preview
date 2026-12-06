# frozen_string_literal: true

module GuestContentPreview
  module SerializedPost
    def cooked
      policy = guest_preview_policy
      return super unless policy && !cooked_hidden
      policy.body(policy.source(object), object)
    end

    private

    def guest_preview_policy
      return @guest_preview_policy if defined?(@guest_preview_policy)
      policy = Policy.for(scope)
      @guest_preview_policy = policy&.restricted?(object) ? policy : nil
    end
  end

  module PostFields
    def raw
      policy = guest_preview_policy
      return super unless policy && !policy.full_crawler_page?
      policy.preview(policy.source(object)).text
    end

    def excerpt
      policy = guest_preview_policy
      return super unless policy && !policy.full_crawler_page?
      return "" if cooked_hidden
      Post.excerpt(policy.preview(policy.source(object)).html)
    end

    def include_link_counts?
      !guest_preview_policy && super
    end

    def include_mentioned_users?
      !guest_preview_policy && super
    end
  end

  module TopicImages
    def image_url
      return nil if guest_preview_hides_topic_image?
      super
    end

    def thumbnails
      return [] if guest_preview_hides_topic_image?
      super
    end

    private

    def guest_preview_hides_topic_image?
      policy = Policy.for(scope)
      topic = object.topic
      return false unless policy && !policy.full_crawler_page?
      return false if policy.topic_excluded?(topic.id) { topic.category_id }
      policy.restrict_author?(topic.first_post&.user_id)
    end
  end

  module TopicLinks
    def include_links?
      policy = Policy.for(scope)
      topic = object.topic
      return false if policy && !policy.topic_excluded?(topic.id) { topic.category_id }
      super
    end
  end

  module ListExcerpt
    def excerpt
      policy = Policy.for(scope)
      policy ? policy.topic_excerpt(object, super) : super
    end
  end

  module SimilarTopicBlurb
    def blurb
      policy = Policy.for(scope)
      policy ? policy.topic_excerpt(object.topic, super) : super
    end
  end

  module SearchBlurb
    def blurb(post, scope: nil)
      policy = Policy.for(scope)
      return super unless policy&.restricted?(post)
      return "" if post.hidden
      self.class.blurb_for(
        cooked: policy.preview(policy.source(post)).html,
        term: @blurb_term,
        blurb_length: @blurb_length,
      )
    end
  end

  module ActivityExcerpt
    def cooked
      policy = Policy.for(scope)
      return super unless policy
      if object.is_a?(Post)
        return super unless policy.restricted?(object)
      else
        return super unless policy.restrict_body?(object.topic_id, object.user_id) { object.category_id }
      end
      return "" if object.hidden
      policy.preview(super).html
    end
  end

  module RevisionAccess
    def can_view_edit_history?(post)
      return false if post && Policy.for(self)&.restricted?(post)
      super
    end
  end

  # Core ERB views read model attributes directly. Only project those getters
  # inside the rendering block. Background jobs and database writes use the originals.
  module TemplateRendering
    KEY = :discourse_guest_content_preview_template

    def self.policy
      ActiveSupport::IsolatedExecutionState[KEY]
    end

    def self.with_policy(policy)
      previous = self.policy
      ActiveSupport::IsolatedExecutionState[KEY] = policy
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[KEY] = previous
    end

    def render(...)
      return super unless request.get? && (request.format.html? || request.format.rss?)
      return super unless %w[topics posts embed list tags categories published_pages static].include?(controller_name)
      policy = Policy.for(guardian)
      return super unless policy
      if policy.full_crawler_page?
        request.env.delete("ANON_CACHE_DURATION")
        no_store
      end
      TemplateRendering.with_policy(policy) do
        if @topic_view && @description_meta.present? && !policy.full_crawler_page?
          @description_meta = @topic_view.topic.excerpt.presence || @topic_view.summary
        end
        if controller_name == "static" && @body && @topic && (post = @topic.first_post)
          @body = post.cooked if policy.restricted?(post)
        end
        super
      end
    end
  end

  module TemplatePost
    def cooked
      policy = TemplateRendering.policy
      return super unless policy&.restricted?(self)
      return "" if hidden
      policy.body(policy.source(self), self)
    end

    def raw
      policy = TemplateRendering.policy
      return super unless policy && !policy.full_crawler_page? && policy.restricted?(self)
      return "" if hidden
      policy.preview(policy.source(self)).text
    end

    def excerpt(maxlength = nil, options = {})
      policy = TemplateRendering.policy
      return super unless policy && !policy.full_crawler_page? && policy.restricted?(self)
      return "" if hidden
      Post.excerpt(policy.preview(policy.source(self)).html, maxlength, options.merge(post: self))
    end

    def image_url
      policy = TemplateRendering.policy
      return nil if policy && !policy.full_crawler_page? && policy.restricted?(self)
      super
    end
  end

  module TemplateTopic
    def excerpt
      policy = TemplateRendering.policy
      policy ? policy.topic_excerpt(self, super) : super
    end

    def banner(guardian = nil)
      if !guardian && SiteSetting.guest_content_preview_enabled && SiteSetting.guest_content_preview_percent < 100
        # MessageBus broadcasts to all sessions. The client fetches its own variant.
        return { key: id, url: url, html: "", guest_content_preview_refresh: true }
      end
      super
    end
  end

  module TemplateTopicImage
    def image_url
      policy = TemplateRendering.policy
      post = desired_post if policy && !policy.full_crawler_page?
      return nil if post && policy.restricted?(post)
      super
    end
  end

  module BannerPreload
    def banner_json
      # The core cache is shared by guests and members. Only store core HTML in it.
      json = TemplateRendering.with_policy(nil) { super }
      policy = Policy.for(@guardian)
      return json unless policy && json != "{}"
      banner = MultiJson.load(json)
      post = Post.includes(:topic).find_by(topic_id: banner["key"], post_number: 1)
      return "{}" unless post && !post.hidden && @guardian.can_see?(post)
      return json unless policy.restricted?(post)
      MultiJson.dump(banner.merge("html" => policy.preview(policy.source(post)).html))
    end
  end
end

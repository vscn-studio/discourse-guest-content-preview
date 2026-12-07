# frozen_string_literal: true

module GuestContentPreview
  module SerializedPost
    def cooked
      policy = guest_preview_policy
      return super unless policy && !cooked_hidden
      policy.body(object)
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
      return "" if cooked_hidden
      policy.preview(object).text
    end

    def excerpt
      policy = guest_preview_policy
      return super unless policy && !policy.full_crawler_page?
      return "" if cooked_hidden
      Post.excerpt(policy.preview(object).html)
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
      post = topic.first_post
      post && policy.restricted?(post)
    end
  end

  module TopicLinks
    def include_links?
      return false unless super
      policy = Policy.for(scope)
      return true unless policy && !policy.full_crawler_page?
      topic = object.topic
      post = topic.first_post
      !(post && policy.restricted?(post)) && !policy.replies_hidden?(topic)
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
      return "" if post.hidden || post.post_number != 1
      self.class.blurb_for(
        cooked: policy.preview(post).html,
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
        return super unless policy.restricted?(object) { object.category_id }
      end
      return "" if object.hidden
      policy.preview(object) { super }.html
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
      return super unless %w[topics posts embed list tags categories published_pages].include?(controller_name)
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
        super
      end
    end
  end

  module TemplatePost
    def cooked
      policy = TemplateRendering.policy
      return super unless policy&.restricted?(self)
      return "" if hidden
      policy.body(self)
    end

    def raw
      policy = TemplateRendering.policy
      return super unless policy && !policy.full_crawler_page? && policy.restricted?(self)
      return "" if hidden
      policy.preview(self).text
    end

    def excerpt(maxlength = nil, options = {})
      policy = TemplateRendering.policy
      return super unless policy && !policy.full_crawler_page? && policy.restricted?(self)
      return "" if hidden
      Post.excerpt(policy.preview(self).html, maxlength, options.merge(post: self))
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

    def banner(...)
      # A banner can be loaded from inside a topic template and cached for all readers.
      TemplateRendering.with_policy(nil) { super }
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
end

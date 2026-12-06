# frozen_string_literal: true

module GuestContentPreview
  module PostReads
    def cooked
      return if render_guest_post_body
      super
    end

    def expand_embed
      return if render_guest_post_body
      super
    end

    def markdown_id
      with_guest_markdown { super }
    end

    def markdown_num
      with_guest_markdown { super }
    end

    private

    def render_guest_post_body
      policy = Policy.for(guardian)
      return false unless policy
      post = find_post_from_params
      return false unless policy.restricted?(post)

      cooked = post.hidden ? I18n.t("flagging.user_must_edit") : policy.body(policy.source(post), post)
      render json: { cooked: cooked }
      true
    end

    def with_guest_markdown(&block)
      policy = Policy.for(guardian)
      policy ? TemplateRendering.with_policy(policy, &block) : yield
    end
  end

  module TopicReads
    # Core selects excerpts with SQL pluck. Apply the policy to the rows
    # it authorized, preserving action metadata and all core validation.
    def excerpts
      super
      policy = Policy.for(guardian)
      return unless policy && response.successful? && @posts.is_a?(Array) && @posts.any?
      return if policy.topic_excluded?(@topic.id) { @topic.category_id }

      records = @topic.posts.where(id: @posts.pluck(:post_id)).index_by(&:id)
      @posts.each do |row|
        post = records[row[:post_id]]
        if !post || post.hidden
          row[:excerpt] = ""
        elsif policy.restrict_body?(@topic.id, post.user_id) { @topic.category_id }
          html = policy.preview(policy.source(post)).html
          row[:excerpt] = PrettyText.excerpt(html, 800, keep_emoji_images: true)
        end
      end
      self.response_body = @posts.to_json
    end
  end

  module NestedActivity
    def activity
      policy = Policy.for(guardian)
      return super unless policy
      TemplateRendering.with_policy(policy) { super }
    end
  end
end

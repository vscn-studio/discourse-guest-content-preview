# frozen_string_literal: true

# name: discourse-guest-content-preview
# about: Show guests a preview of the opening post and a configurable number of complete replies.
# version: 1.1.0
# authors: HansJack
# url: https://github.com/vscn-studio/discourse-guest-content-preview

enabled_site_setting :guest_content_preview_enabled
register_asset "stylesheets/guest-content-preview.scss"

require_relative "lib/guest_content_preview/preview"
require_relative "lib/guest_content_preview/policy"
require_relative "lib/guest_content_preview/presentation"
require_relative "lib/guest_content_preview/controllers"
require_relative "lib/guest_content_preview/admin"

after_initialize do
  reloadable_patch do
    metadata.singleton_class.prepend(GuestContentPreview::PluginDescription)
    SiteSetting.singleton_class.prepend(GuestContentPreview::SettingNames)
    BasicPostSerializer.prepend(GuestContentPreview::SerializedPost)
    PostSerializer.prepend(GuestContentPreview::PostFields)
    TopicViewSerializer.prepend(GuestContentPreview::TopicImages)
    TopicViewDetailsSerializer.prepend(GuestContentPreview::TopicLinks)
    ListableTopicSerializer.prepend(GuestContentPreview::ListExcerpt)
    SimilarTopicSerializer.prepend(GuestContentPreview::SimilarTopicBlurb)
    Search::GroupedSearchResults.prepend(GuestContentPreview::SearchBlurb)
    UserActionSerializer.prepend(GuestContentPreview::ActivityExcerpt)
    GroupPostSerializer.prepend(GuestContentPreview::ActivityExcerpt)
    Guardian.prepend(GuestContentPreview::RevisionAccess)

    ApplicationController.prepend(GuestContentPreview::TemplateRendering)
    PostsController.prepend(GuestContentPreview::PostReads)
    TopicsController.prepend(GuestContentPreview::TopicReads)
    Post.prepend(GuestContentPreview::TemplatePost)
    Topic.prepend(GuestContentPreview::TemplateTopic)
    TopicView.prepend(GuestContentPreview::TemplateTopicImage)
    ApplicationController.include(GuestContentPreview::ReplyStreams)
    TopicsController.around_action(:with_guest_reply_visibility, only: %i[show posts post_ids wordpress feed])
    PostsController.around_action(:with_guest_reply_visibility, only: %i[replies reply_history markdown_num])
    EmbedController.around_action(:with_guest_reply_visibility, only: :comments)
    if defined?(NestedReplies::TreeLoader)
      NestedReplies::TreeLoader.prepend(GuestContentPreview::NestedReplyVisibility)
    end
  end

  TopicView.apply_custom_default_scope do |scope, view|
    policy = ActiveSupport::IsolatedExecutionState[GuestContentPreview::ReplyStreams::KEY]
    policy ? policy.visible_posts(scope, view.topic) : scope
  end

  add_to_serializer(
    :topic_view,
    :guest_content_preview_replies_login_url,
    include_condition: -> { GuestContentPreview::Policy.for(scope)&.replies_hidden?(object.topic) },
  ) { GuestContentPreview::Policy.for(scope).login_url(object.topic.relative_url) }

  register_anonymous_cache_key(:guestpreview) do
    GuestContentPreview::Policy.cache_segment(@env)
  end

  register_html_builder("server:topic-show-after-posts-crawler") do |controller|
    topic = controller.instance_variable_get(:@topic_view).topic
    policy = GuestContentPreview::Policy.for(controller.guardian)
    if policy&.replies_hidden?(topic)
      policy.login_footer(topic.relative_url, "js.guest_content_preview.log_in_replies")
    end
  end

  register_html_builder("server:topic-show-crawler-post-end") do |controller, post:|
    policy = GuestContentPreview::Policy.for(controller.guardian)
    if policy&.restricted?(post)
      <<~HTML
        <meta itemprop="isAccessibleForFree" content="false">
        <div itemprop="hasPart" itemscope itemtype="https://schema.org/WebPageElement">
          <meta itemprop="isAccessibleForFree" content="false">
          <meta itemprop="cssSelector" content="#post_#{post.post_number.to_i} .post">
        </div>
      HTML
    end
  end
end

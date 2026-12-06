# frozen_string_literal: true

# name: discourse-guest-content-preview
# about: Show guests a configurable preview of each post and reply, with a link to log in and read the full post.
# version: 1.0.0
# authors: HansJack
# url: https://github.com/vscn-studio/discourse-guest-content-preview

enabled_site_setting :guest_content_preview_enabled
register_asset "stylesheets/guest-content-preview.scss"

require_relative "lib/guest_content_preview/preview"
require_relative "lib/guest_content_preview/policy"
require_relative "lib/guest_content_preview/presentation"
require_relative "lib/guest_content_preview/controllers"

after_initialize do
  reloadable_patch do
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
    ApplicationLayoutPreloader.prepend(GuestContentPreview::BannerPreload)
    if defined?(NestedTopicsController)
      NestedTopicsController.prepend(GuestContentPreview::NestedActivity)
    end
  end

  register_anonymous_cache_key(:guestpreview) do
    GuestContentPreview::Policy.cache_segment(@env)
  end

  register_html_builder("server:topic-show-crawler-post-end") do |controller, post:|
    policy = GuestContentPreview::Policy.for(controller.guardian)
    if policy&.restricted?(post)
      <<~HTML
        <meta itemprop="isAccessibleForFree" content="false">
        <div itemprop="hasPart" itemscope itemtype="https://schema.org/WebPageElement">
          <meta itemprop="isAccessibleForFree" content="false">
          <meta itemprop="cssSelector" content=".guest-content-preview-post-#{post.id.to_i}">
        </div>
      HTML
    end
  end
end

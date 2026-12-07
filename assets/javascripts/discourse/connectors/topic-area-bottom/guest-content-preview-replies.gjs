import { i18n } from "discourse-i18n";

<template>
  {{#if @outletArgs.model.guest_content_preview_replies_login_url}}
    <div class="guest-content-preview-footer" data-nosnippet>
      <a
        class="btn btn-default raw-link"
        href={{@outletArgs.model.guest_content_preview_replies_login_url}}
        rel="nofollow noreferrer"
      >
        {{i18n "guest_content_preview.log_in_replies"}}
      </a>
    </div>
  {{/if}}
</template>

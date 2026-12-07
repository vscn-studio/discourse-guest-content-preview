# frozen_string_literal: true

module GuestContentPreview
  module PluginDescription
    def about
      I18n.t("guest_content_preview.description", default: super)
    end
  end

  module SettingNames
    def humanized_names(name)
      return super unless name.to_s.start_with?("guest_content_preview_")
      I18n.t("guest_content_preview.setting_names.#{name}", default: super)
    end
  end
end

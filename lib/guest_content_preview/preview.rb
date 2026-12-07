# frozen_string_literal: true

require "loofah"

module GuestContentPreview
  class Preview
    TAGS = %w[
      p br wbr hr div span h1 h2 h3 h4 h5 h6 strong b em i u s del ins sub sup kbd
      big strike mark small abbr cite q samp var time ruby rb rt rp bdi bdo section article header footer
      blockquote aside pre code ul ol li dl dt dd table caption colgroup col thead tbody tfoot
      tr th td details summary figure figcaption a img picture audio video source track input iframe
    ].freeze
    FORMATTING_ATTRIBUTES = %w[class id dir lang style data-wrap].freeze
    ATTRIBUTES = {
      "a" => %w[href name rel target title aria-label data-download-href data-target-width data-target-height data-large-src],
      "img" => %w[src srcset sizes alt title role width height loading data-base62-sha1 data-small-upload data-orig-src],
      "audio" => %w[src controls preload],
      "video" => %w[src controls preload poster width height playsinline muted loop],
      "source" => %w[src srcset sizes type media],
      "track" => %w[src default label kind srclang],
      "iframe" => %w[src width height title loading frameborder allow allowfullscreen sandbox referrerpolicy scrolling],
      "abbr" => %w[title],
      "div" => %w[align],
      "p" => %w[align],
      "ol" => %w[start type reversed],
      "li" => %w[value],
      "colgroup" => %w[span],
      "col" => %w[span],
      "td" => %w[colspan rowspan align],
      "th" => %w[colspan rowspan align scope],
      "details" => %w[open],
      "input" => %w[type checked disabled],
      "time" => %w[datetime],
      "aside" => %w[data-post data-topic data-username],
      "pre" => %w[data-code-wrap],
    }.freeze
    BLOCKS = "p, br, hr, div, blockquote, pre, li, tr, dt, dd, h1, h2, h3, h4, h5, h6"
    ATOMIC_ELEMENTS = %w[img picture video audio hr input iframe].freeze
    VIDEO_ATTRIBUTES = {
      "video-placeholder-container" => %w[data-video-src data-orig-src data-thumbnail-src data-video-base62-sha1],
      "lazy-video-container" => %w[data-video-id data-video-title data-video-start-time data-provider-name],
    }.freeze
    SAFE_URL = %r{\A(?:https?://|/|#|mailto:)}i
    HIDDEN_STYLE = /(?:\A|;)\s*(?:display\s*:\s*none|visibility\s*:\s*(?:hidden|collapse))\s*(?:!\s*important\s*)?(?:;|\z)/i
    ONEBOX_RATIO = %r{(?:\A|;)\s*--aspect-ratio\s*:\s*(\d+(?:\.\d+)?(?:\s*/\s*\d+(?:\.\d+)?)?)\s*(?=;|\z)}

    attr_reader :html

    def initialize(cooked, percent)
      @fragment = parse(cooked)
      prepare_fragment
      trim(percent)
      @html = @fragment.to_html
    end

    def text
      @text ||= begin
        copy = @fragment.dup
        copy.css(BLOCKS).each { |node| node.add_next_sibling("\n") }
        copy.text.strip
      end
    end

    private

    def parse(cooked)
      Nokogiri::HTML5.fragment(cooked.to_s)
    rescue ArgumentError
      # Legacy/imported HTML can exceed the HTML5 parser's depth or attribute limit.
      Nokogiri::HTML5.fragment("")
    end

    def prepare_fragment
      @fragment.css("script, style, template, noscript, textarea, object, embed, svg, canvas, [hidden], [aria-hidden='true']").remove
      frames = @fragment.css("iframe")
      if frames.any?
        origins = defined?(::Oneboxer) ? ::Oneboxer.allowed_iframe_origins : []
        allowed = origins.empty? ? [] : ::Onebox::Engine.origins_to_regexes(origins)
        frames.each do |frame|
          src = frame["src"].to_s
          if src.match?(%r{\Ahttps?://}i) && allowed.any? { |pattern| pattern.match?(src) }
            frame.children.remove
          else
            frame.remove
          end
        end
      end
      @fragment.css("input").each do |input|
        if input["type"].to_s.casecmp?("checkbox")
          input["disabled"] = "disabled"
        else
          input.remove
        end
      end
      @fragment.xpath(".//comment()").remove
      @fragment.xpath(".//*").each do |node|
        if TAGS.include?(node.name)
          keep_formatting(node)
        else
          node.replace(node.children)
        end
      end
    end

    def keep_formatting(node)
      allowed = ATTRIBUTES[node.name]
      if (video = video_attributes(node))
        allowed = allowed | video
      end
      node.attribute_nodes.each do |attribute|
        name = attribute.name
        unless FORMATTING_ATTRIBUTES.include?(name) || allowed&.include?(name)
          attribute.remove
          next
        end
        case name
        when "style"
          return node.remove if HIDDEN_STYLE.match?(attribute.value)
          css = Loofah::HTML5::Scrub.scrub_css(attribute.value)
          # Discourse's Onebox stylesheet reads this numeric custom property.
          ratio = attribute.value[ONEBOX_RATIO, 1]
          css = "#{css}--aspect-ratio:#{ratio};" if ratio
          if css.empty?
            attribute.remove
          else
            node["style"] = css
          end
        when "href", "src", "poster", "data-download-href", "data-small-upload",
             "data-large-src", "data-video-src", "data-thumbnail-src"
          attribute.remove unless SAFE_URL.match?(attribute.value)
        when "data-orig-src"
          attribute.remove unless SAFE_URL.match?(attribute.value) || attribute.value.start_with?("upload://")
        when "srcset"
          attribute.remove unless attribute.value.split(",").all? { |url| SAFE_URL.match?(url.lstrip) }
        when "rel"
          node["rel"] = (attribute.value.split & %w[nofollow ugc sponsored noopener noreferrer]).join(" ")
        end
      end
    end

    def video_attributes(node)
      return unless node.name == "div"
      attributes = VIDEO_ATTRIBUTES.values_at(*node.classes).compact.first
      attributes if attributes && node.text.strip.empty?
    end

    def lightbox?(node)
      return false unless node.name == "a" && node.classes.include?("lightbox") &&
        node.parent.classes.include?("lightbox-wrapper") && node.at_xpath("./img")

      node.children.all? do |child|
        child.name == "img" || (child.name == "div" && child.classes.include?("meta")) ||
          (child.text? && child.content.strip.empty?)
      end
    end

    # Keep a native player's sources, or an image's lightbox caption and link,
    # together when the cutoff falls immediately after the media.
    def each_leaf(parent, &block)
      parent.children.each do |node|
        if node.text? || ATOMIC_ELEMENTS.include?(node.name) || video_attributes(node) || lightbox?(node)
          yield node
        else
          each_leaf(node, &block)
        end
      end
    end

    def trim(percent)
      leaves = enum_for(:each_leaf, @fragment).to_a
      lengths = leaves.map do |node|
        next 1 unless node.text?
        value = node.content
        # Pretty-printed HTML inserts newlines between blocks.
        next 0 if value.include?("\n") && value.strip.empty? && !node.ancestors("pre").any?
        value.each_grapheme_cluster.count
      end
      remaining = lengths.sum * percent / 100
      return @fragment.children.remove if remaining.zero?

      leaves.zip(lengths).each do |node, length|
        if remaining > length
          remaining -= length
          next
        end

        cut_inside = remaining < length
        if cut_inside
          node.content = node.content.each_grapheme_cluster.take(remaining).join
        end
        # A partially displayed link can carry its entire label in its URL.
        until node == @fragment
          if cut_inside && node.element?
            node.remove_attribute("id")
            node.remove_attribute("title")
            if node.name == "a"
              %w[href name aria-label data-download-href].each { |name| node.remove_attribute(name) }
            elsif node.name.match?(/\Ah[1-6]\z/)
              # Discourse derives the heading anchor's name and href from the full heading.
              node.css("a.anchor").each { |anchor| anchor.remove if anchor.text.empty? }
            end
          end
          while (sibling = node.next_sibling)
            cut_inside = true
            sibling.remove
          end
          node = node.parent
        end
        break
      end
    end
  end
end

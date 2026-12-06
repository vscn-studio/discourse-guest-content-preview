# frozen_string_literal: true

require "nokogiri"

module GuestContentPreview
  class Preview
    TAGS = %w[
      p br hr div span h1 h2 h3 h4 h5 h6 strong b em i u s del ins sub sup kbd
      blockquote aside pre code ul ol li dl dt dd table thead tbody tfoot tr th td
      details summary figure figcaption a img audio video
    ].freeze
    ATTRIBUTES = {
      "a" => %w[href rel],
      "img" => %w[src alt width height],
      "audio" => %w[src controls],
      "video" => %w[src controls poster],
      "ol" => %w[start],
      "td" => %w[colspan rowspan],
      "th" => %w[colspan rowspan],
    }.freeze
    BLOCKS = "p, br, hr, div, blockquote, pre, li, tr, dt, dd, h1, h2, h3, h4, h5, h6"
    LEAVES = ".//text() | .//img | .//video | .//audio | .//hr"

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
      @fragment.css("script, style, template, noscript, textarea, iframe, object, embed, svg, canvas, [hidden], [aria-hidden='true']").remove
      @fragment.xpath(".//comment()").remove
      @fragment.css("audio, video").each do |node|
        node["src"] ||= node.at_css("source[src]")&.[]("src").to_s
        node["controls"] = "controls"
        node.children.remove
      end

      @fragment.xpath(".//*").each do |node|
        if TAGS.include?(node.name)
          allowed = ATTRIBUTES[node.name]
          if node.name == "a" && node["rel"]
            node["rel"] = (node["rel"].split & %w[nofollow ugc sponsored noopener noreferrer]).join(" ")
          end
          node.attribute_nodes.each do |attribute|
            name = attribute.name
            safe_url = !%w[href src poster].include?(name) ||
              attribute.value.match?(%r{\A(?:https?://|/|#|mailto:)}i)
            attribute.remove unless allowed&.include?(name) && safe_url
          end
        else
          node.replace(node.children)
        end
      end
    end

    def trim(percent)
      leaves = @fragment.xpath(LEAVES)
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
          node.remove_attribute("href") if cut_inside && node.name == "a"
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

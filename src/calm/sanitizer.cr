require "html"

module Calm
  module Sanitizer
    ALLOWED_TAGS = %w(
      b strong i em u s strike br p div span
      ul ol li blockquote pre code
      h1 h2 h3 h4 h5 h6 hr a
    )

    def self.sanitize(html : String?) : String
      return "" unless html

      # Make everithing secure (XSS protection)
      escaped = HTML.escape(html)

      # Restoring secure tags which does not contain tag (ex.: &lt;b&gt; -> <b>)
      ALLOWED_TAGS.each do |tag|
        next if tag == "a"
        escaped = escaped.gsub(/&lt;(\/?#{tag})\s*&gt;/i, "<\\1>")
      end

      # Restoring secure <a href="http(s)://..."> links (removing javascript)
      escaped = escaped.gsub(/&lt;a\s+href=&quot;(https?:\/\/[^&quot;]+)&quot;\s*&gt;/i) do |_, match|
        %(<a href="#{match[1]}" target="_blank" rel="noopener noreferrer">)
      end
      escaped = escaped.gsub(/&lt;\/a&gt;/i, "</a>")

      # Keeping newlines
      escaped
    end
  end
end

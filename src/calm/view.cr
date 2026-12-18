require "html"

module Calm
  class HtmlBuilder
    getter io = IO::Memory.new
    getter csrf_token : String

    def initialize(@csrf_token : String = "")
    end

    {% for tag in %w(
                    html head body title meta link script style
                    header nav main footer section article aside
                    h1 h2 h3 h4 h5 h6 p div span
                    a ul ol li dl dt dd
                    form label input textarea select option button
                    table thead tbody tfoot tr th td
                    strong em b i u s small mark code pre blockquote
                    figure figcaption details summary
                  ) %}
      def {{ tag.id }}(**attrs, &block)
        render_tag({{ tag }}, **attrs) { yield }
      end

      def {{ tag.id }}(text : String? = nil, **attrs)
        render_tag({{ tag }}, **attrs) { @io << HTML.escape(text) if text }
      end
    {% end %}

    def form(**attrs, &block)
      render_tag("form", **attrs) do
        unless @csrf_token.empty?
          @io << %(<input type="hidden" name="csrf_token" value="#{HTML.escape(@csrf_token)}">)
        end
        yield
      end
    end

    def raw(html : String)
      @io << html
    end

    private def render_tag(tag_name, **attrs, &)
      @io << "<" << tag_name
      attrs.each do |k, v|
        attr_name = k.to_s.gsub('_', '-')
        @io << " " << attr_name << "=\"" << HTML.escape(v.to_s) << "\""
      end
      @io << ">"
      yield
      @io << "</" << tag_name << ">"
    end

    def to_s
      @io.to_s
    end
  end

  class FormBuilder(T)
    def initialize(@ui : HtmlBuilder, @record : T)
    end

    def text_field(field : Symbol, placeholder : String? = nil, required : Bool = true)
      val = read_field(field)
      attrs = {type: "text", name: field.to_s, value: val, placeholder: placeholder || field.to_s.capitalize}
      required ? @ui.input(**attrs, required: "true") : @ui.input(**attrs)
    end

    def password_field(field : Symbol, placeholder : String? = nil, required : Bool = true)
      attrs = {type: "password", name: field.to_s, placeholder: placeholder || field.to_s.capitalize}
      required ? @ui.input(**attrs, required: "true") : @ui.input(**attrs)
    end

    def text_area(field : Symbol, placeholder : String? = nil, required : Bool = true)
      val = read_field(field)
      attrs = {name: field.to_s, placeholder: placeholder || field.to_s.capitalize}
      if required
        @ui.textarea(**attrs, required: "true") { @ui.raw(HTML.escape(val)) }
      else
        @ui.textarea(**attrs) { @ui.raw(HTML.escape(val)) }
      end
    end

    def submit(label : String = "Save")
      @ui.button(label, type: "submit")
    end

    private def read_field(field : Symbol) : String
      json = JSON.parse(@record.to_json)
      json[field.to_s]?.try(&.to_s) || ""
    rescue
      ""
    end
  end

  abstract class View
    property current_user : Calm::Authenticatable?
    property flash : Flash?

    def initialize(@ui : HtmlBuilder, @current_user : Calm::Authenticatable? = nil, @flash : Flash? = nil)
    end

    def user
      {% if parse_type("User").resolve? %}
        @current_user.as?(User)
      {% else %}
        @current_user
      {% end %}
    end

    def safe_html(content : String?)
      @ui.raw(Calm::Sanitizer.sanitize(content))
    end

    def p(text = nil, **attrs)
      @ui.p(text, **attrs)
    end

    def form_for(record : T, url : String, htmx_target : String? = nil, htmx_swap : String = "outerHTML", &block : FormBuilder(T) -> Nil) forall T
      is_new = record.id.nil?
      builder = FormBuilder.new(@ui, record)

      if htmx_target
        if is_new
          @ui.form(hx_post: url, hx_target: htmx_target, hx_swap: htmx_swap, hx_on__after_request: "this.reset()") { yield builder }
        else
          @ui.form(hx_patch: url, hx_target: htmx_target, hx_swap: htmx_swap) { yield builder }
        end
      else
        @ui.form(action: url, method: "POST") { yield builder }
      end
    end

    macro method_missing(call)
            @ui.{{ call }}
          end

    def self.render(context : HTTP::Server::Context, csrf : String, fragment : Bool = false, current_user : Calm::Authenticatable? = nil, flash : Flash? = nil, &block : (self -> Nil)) : String
      builder = HtmlBuilder.new(csrf)
      view = new(builder, current_user, flash)
      yield view
      inner_html = builder.to_s

      is_htmx = context.request.headers["HX-Request"]? == "true"
      return inner_html if fragment || is_htmx

      {% if parse_type("ApplicationView").resolve? %}
        if self != ApplicationView
          layout_builder = HtmlBuilder.new(csrf)
          ApplicationView.new(layout_builder, current_user, flash).layout(inner_html)
          return "<!DOCTYPE html>" + layout_builder.to_s
        end
      {% end %}

      inner_html
    end
  end
end

require "html"

module Calm
  class HtmlBuilder
    getter io = IO::Memory.new
    getter csrf_token : String

    def initialize(@csrf_token : String = "")
    end

    {% for tag in %w(
                    html head body title script style
                    header nav main footer section article aside hgroup
                    h1 h2 h3 h4 h5 h6 p div span
                    a ul ol li dl dt dd
                    form label   textarea select option button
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

    # ÚJ: Önzáró (void) HTML tagek (nincs zárótagjuk és szöveges tartalmuk)
    {% for tag in %w(hr br img meta link input source track wbr embed param) %}
      def {{ tag.id }}(**attrs)
        @io << "<" << {{ tag }}
        attrs.each do |k, v|
          attr_name = k.to_s.gsub('_', '-')
          @io << " " << attr_name << "=\"" << HTML.escape(v.to_s) << "\""
        end
        @io << ">"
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
    property current_path : String = ""

    def initialize(@ui : HtmlBuilder, @current_user : Calm::Authenticatable? = nil, @flash : Flash? = nil, @current_path : String = "")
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

    def render_menu
      Calm::MenuItem.roots.each do |item|
        kids = item.children
        if kids.empty?
          @ui.li { @ui.a(item.label, href: item.resolved_url) }
        else
          @ui.li do
            @ui.details(role: "list") do
              @ui.summary(item.label, "aria-haspopup": "listbox")
              @ui.ul(role: "listbox") do
                @ui.li { @ui.a(item.label, href: item.resolved_url) }
                kids.each do |child|
                  @ui.li { @ui.a(child.label, href: child.resolved_url) }
                end
              end
            end
          end
        end
      end
    end

    def rich_text_editor(field_name : String, initial_html : String = "")
      @ui.link(rel: "stylesheet", href: "https://cdn.jsdelivr.net/npm/quill@2.0.2/dist/quill.snow.css")
      @ui.script(src: "https://cdn.jsdelivr.net/npm/quill@2.0.2/dist/quill.js") { }
      @ui.style do
        @ui.raw <<-CSS
            .ql-toolbar.ql-snow { background: #f8fafc; border-radius: 6px 6px 0 0; }
            .ql-toolbar.ql-snow button,
            .ql-toolbar.ql-snow [role="button"] {
            width: auto !important;
            margin: 0 !important;
            padding: 3px 6px !important;
            background: transparent !important;
            border: none !important;
            box-shadow: none !important;
            color: #1e293b !important;
            }
            .ql-toolbar.ql-snow .ql-picker-options {
            background: #ffffff !important;
            color: #1e293b !important;
            border: 1px solid #cbd5e1 !important;
            padding: 4px !important;
            }
            .ql-toolbar.ql-snow .ql-picker-item {
            display: block !important;
            padding: 4px 8px !important;
            color: #1e293b !important;
            }
            .ql-toolbar.ql-snow .ql-picker-item:hover {
            background: #f1f5f9 !important;
            }
            .ql-container.ql-snow { background: #ffffff; color: #111827; border-radius: 0 0 6px 6px; font-size: 1rem; }
            .ql-editor h1, .ql-editor h2, .ql-editor h3, .ql-editor p { color: #111827; }
            CSS
      end

      @ui.div(id: "editor-#{field_name}", style: "height: 250px; margin-bottom: 1rem;") do
        @ui.raw(Calm::Sanitizer.sanitize(initial_html))
      end
      @ui.input(type: "hidden", name: field_name, id: "input-#{field_name}", value: initial_html)

      @ui.script do
        @ui.raw <<-JS
            (() => {
              const quill = new Quill('#editor-#{field_name}', {
                theme: 'snow',
                modules: {
                  toolbar: [
                    ['bold', 'italic', 'underline', 'strike'],
                    [{ 'header': [2, 3, false] }],
                    [{ 'list': 'ordered'}, { 'list': 'bullet' }],
                    ['blockquote', 'code-block', 'link', 'clean']
                  ]
                }
              });
              const hiddenInput = document.getElementById('input-#{field_name}');
              quill.on('text-change', () => {
                hiddenInput.value = quill.root.innerHTML;
              });
            })();
            JS
      end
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
      req_path = context.request.path
      builder = HtmlBuilder.new(csrf)
      view = new(builder, current_user, flash, req_path)
      yield view
      inner_html = builder.to_s

      is_htmx = context.request.headers["HX-Request"]? == "true"
      return inner_html if fragment || is_htmx

      {% if parse_type("ApplicationView").resolve? %}
        if self != ApplicationView
          layout_builder = HtmlBuilder.new(csrf)
          ApplicationView.new(layout_builder, current_user, flash, req_path).layout(inner_html)
          return "<!DOCTYPE html>" + layout_builder.to_s
        end
      {% end %}

      inner_html
    end

    def asset_path(path : String) : String
      clean_path = path.starts_with?("/") ? path : "/#{path}"
      disk_path = File.join("public", clean_path)

      if File.exists?(disk_path)
        mtime = File.info(disk_path).modification_time.to_unix
        "#{clean_path}?v=#{mtime}"
      else
        clean_path
      end
    end

    def stylesheet_link_tag(path : String)
      @ui.link(rel: "stylesheet", href: asset_path(path))
    end

    def javascript_include_tag(path : String, defer : Bool = true)
      if defer
        @ui.script(src: asset_path(path), defer: "true") { }
      else
        @ui.script(src: asset_path(path)) { }
      end
    end
  end
end

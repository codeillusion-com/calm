require "radix"

module Calm
  class Router
    alias Action = HTTP::Server::Context -> Nil

    def initialize
      @tree = Radix::Tree(Action).new
    end

    def add(method : String, path : String, action : Action)
      @tree.add("/#{method}#{path}", action)
    end

    {% for http_method in %w(GET POST PUT PATCH DELETE) %}
      macro {{ http_method.downcase.id }}(path, to = nil)
        \{%
          parts = to.split("#")
          base = parts[0].split("::").map(&.camelcase).join("::").id
          controller = "#{base}Controller".id
          policy = "#{base}Policy".id
          action = parts[1].id
        \%}
        Calm::Application.router.add({{ http_method }}, \{{ path }}, ->(ctx : HTTP::Server::Context) do
          ctrl = \{{ controller }}.new(ctx)
          if ctrl.execute_before_filters
            \{% if parse_type(policy.stringify).resolve? %}
              unless \{{ policy }}.new(ctx).\{{ action }}?
                ctx.response.status_code = 403
                ctx.response.print("403 - Forbidden")
                next
              end
            \{% end %}
            ctrl.\{{ action }}
          end
          nil
        end)
      end
    {% end %}

    def call(context : HTTP::Server::Context)
      lookup_path = "/#{context.request.method}#{context.request.path}"
      result = @tree.find(lookup_path)

      if result.found? && (action = result.payload)
        result.params.each do |name, value|
          context.request.headers["X-Route-Param-#{name}"] = URI.decode(value)
        end
        begin
          action.call(context)
        rescue ex : Calm::RecordNotFound
          context.response.status_code = 404
          context.response.content_type = "text/plain; charset=utf-8"
          context.response.print("404 - #{ex.message}")
        end
      else
        context.response.status_code = 404
        context.response.content_type = "text/plain; charset=utf-8"
        context.response.print("404 - Not Found")
      end
    end
  end
end

require "http/server"
require "log"
require "random/secure"

module Calm
  class Application
    class_getter router = Router.new

    def self.routes(&block)
      with router yield
    end

    def self.run(host = "127.0.0.1", port = 3000)
      Health.register_defaults!

      handlers = [] of HTTP::Handler
      handlers << RequestLoggerHandler.new
      handlers << ObservabilityHandler.new
      handlers << FaviconHandler.new

      if Dir.exists?("public")
        handlers << AssetCacheHandler.new
        handlers << HTTP::StaticFileHandler.new("public", fallthrough: true, directory_listing: false)
      end

      server = HTTP::Server.new(handlers) { |ctx| router.call(ctx) }
      setup_graceful_shutdown(server)

      address = server.bind_tcp(host, port)
      Log.info { "Calm server listening on http://#{address}" }
      server.listen
    end

    private def self.setup_graceful_shutdown(server : HTTP::Server)
      shutting_down = false
      handler = ->(signal : Signal) do
        return if shutting_down
        shutting_down = true
        Log.info { "Received #{signal}, shutting down gracefully..." }
        server.close
        Database.connection.close
        Log.info { "Database connections closed. Goodbye!" }
        exit 0
      end

      Signal::INT.trap(&handler)
      Signal::TERM.trap(&handler)
    end
  end

  class FaviconHandler
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      if context.request.path == "/favicon.ico"
        context.response.status_code = 301
        context.response.headers["Location"] = "/favicon.svg"
        return
      end
      call_next(context)
    end
  end

  class RequestLoggerHandler
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      start = Time.monotonic
      req_id = Random::Secure.hex(4)
      context.response.headers["X-Request-Id"] = req_id

      call_next(context)

      elapsed = (Time.monotonic - start).total_milliseconds.round(2)
      Metrics.record_request(context.response.status_code, elapsed)

      unless context.request.path.starts_with?("/q/")
        Log.info { "[#{req_id}] #{context.request.method} #{context.request.path} -> #{context.response.status_code} (#{elapsed}ms)" }
      end
    end
  end

  class ObservabilityHandler
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      case context.request.path
      when "/q/health/live"
        code, body = Health.check_live
        send_json(context, code, body)
      when "/q/health/ready"
        code, body = Health.check_ready
        send_json(context, code, body)
      when "/q/health"
        code, body = Health.check_all
        send_json(context, code, body)
      when "/q/metrics"
        context.response.status_code = 200
        context.response.content_type = "text/plain; version=0.0.4; charset=utf-8"
        context.response.print(Metrics.to_prometheus)
      else
        call_next(context)
      end
    end

    private def send_json(context, code : Int32, body : String)
      context.response.status_code = code
      context.response.content_type = "application/json; charset=utf-8"
      context.response.print(body)
    end
  end

  class AssetCacheHandler
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      if context.request.query_params.has_key?("v")
        context.response.headers["Cache-Control"] = "public, max-age=31536000, immutable"
      end
      call_next(context)
    end
  end
end

require "http/cookie"
require "random/secure"
require "json"

module Calm
  struct Params
    def initialize(@raw : Hash(String, String))
    end

    def [](key : String) : String
      @raw[key]
    end

    def []?(key : String) : String?
      @raw[key]?
    end

    def string(key : String, default : String = "") : String
      @raw[key]?.try(&.strip) || default
    end

    def int(key : String, default : Int32 = 0) : Int32
      @raw[key]?.try(&.to_i?) || default
    end

    def int?(key : String) : Int32?
      @raw[key]?.try(&.to_i?)
    end

    def bool(key : String) : Bool
      val = @raw[key]?.try(&.downcase)
      val == "true" || val == "1" || val == "on"
    end
  end

  class Flash
    getter now = Hash(String, String).new
    @next = Hash(String, String).new

    def initialize(context : HTTP::Server::Context)
      if cookie = context.request.cookies["calm_flash"]?
        begin
          parsed = Hash(String, String).from_json(URI.decode(cookie.value))
          @now.merge!(parsed)
        rescue
        end
        context.response.cookies << HTTP::Cookie.new(name: "calm_flash", value: "", expires: Time.unix(0), path: "/")
      end
    end

    def [](key : Symbol | String) : String?
      @now[key.to_s]?
    end

    def []=(key : Symbol | String, message : String)
      @next[key.to_s] = message
    end

    def any? : Bool
      !@now.empty?
    end

    def persist(context : HTTP::Server::Context)
      return if @next.empty?
      cookie = HTTP::Cookie.new(
        name: "calm_flash",
        value: URI.encode(@next.to_json),
        http_only: true,
        path: "/"
      )
      context.response.cookies << cookie
    end
  end

  module CurrentUserHelper
    def current_user_id : Int32?
      if auth_header = @context.request.headers["Authorization"]?
        if auth_header.starts_with?("Bearer ")
          return Auth.decode(auth_header.sub("Bearer ", ""))
        end
      end

      if cookie = @context.request.cookies["auth_token"]?
        return Auth.decode(cookie.value)
      end

      nil
    end

    def logged_in? : Bool
      !current_user_id.nil?
    end
  end

  class Policy
    include CurrentUserHelper

    def initialize(@context : HTTP::Server::Context)
    end

    macro method_missing(call)
      true
    end
  end

  class Controller
    include CurrentUserHelper
    getter context : HTTP::Server::Context
    @typed_params : Params?
    @flash : Flash?

    def initialize(@context : HTTP::Server::Context)
    end

    def params : Params
      @typed_params ||= Params.new(parse_raw_params)
    end

    def flash : Flash
      @flash ||= Flash.new(@context)
    end

    private def parse_raw_params : Hash(String, String)
      all_params = Hash(String, String).new

      if body = @context.request.body
        content_type = @context.request.headers["Content-Type"]? || ""
        if content_type.includes?("application/x-www-form-urlencoded")
          URI::Params.parse(body.gets_to_end) { |k, v| all_params[k] = v }
        end
      end

      @context.request.query_params.each { |k, v| all_params[k] = v }

      @context.request.headers.each do |k, values|
        if k.starts_with?("X-Route-Param-")
          all_params[k.sub("X-Route-Param-", "").downcase] = values.first
        end
      end

      all_params
    end

    def current_user : Calm::Authenticatable?
      nil
    end

    def csrf_token : String
      if existing = @context.request.cookies["csrf_token"]?
        return existing.value
      end
      token = Random::Secure.hex(24)
      @context.response.cookies << HTTP::Cookie.new(name: "csrf_token", value: token, path: "/", http_only: true)
      token
    end

    def verify_csrf! : Bool
      return true if @context.request.method == "GET" || @context.request.method == "HEAD"
      return true if @context.request.headers["Authorization"]?.try(&.starts_with?("Bearer "))

      cookie_token = @context.request.cookies["csrf_token"]?.try(&.value)
      submitted_token = params["csrf_token"]? || @context.request.headers["X-CSRF-Token"]?

      !cookie_token.nil? && cookie_token == submitted_token
    end

    protected def sign_in(user_id : Int32) : String
      token = Auth.encode(user_id)
      @context.response.cookies << HTTP::Cookie.new(name: "auth_token", value: token, http_only: true, path: "/")
      token
    end

    protected def sign_out
      @context.response.cookies << HTTP::Cookie.new(name: "auth_token", value: "", expires: Time.unix(0), path: "/")
    end

    protected def render(view_class : View.class, &block)
      flash.persist(@context)
      html = view_class.render(@context, csrf_token, fragment: false, current_user: current_user, flash: flash) { |v| yield v }
      render_html(html)
    end

    protected def fragment(view_class : View.class, &block)
      html = view_class.render(@context, csrf_token, fragment: true, current_user: current_user, flash: flash) { |v| yield v }
      render_html(html)
    end

    protected def render_json(data, status_code : Int32 = 200)
      @context.response.status_code = status_code
      @context.response.content_type = "application/json; charset=utf-8"
      @context.response.print(data.to_json)
    end

    protected def render_html(html : String, status_code : Int32 = 200)
      @context.response.status_code = status_code
      @context.response.content_type = "text/html; charset=utf-8"
      @context.response.print(html)
    end

    protected def redirect_to(path : String, notice : String? = nil, alert : String? = nil)
      flash[:notice] = notice if notice
      flash[:alert] = alert if alert
      flash.persist(@context)
      @context.response.status_code = 302
      @context.response.headers["Location"] = path
    end

    def execute_before_filters : Bool
      unless verify_csrf!
        render_html("422 - Invalid CSRF token", 422)
        return false
      end
      true
    end

    protected def stream_sse(&block : EventStream -> Nil)
      @context.response.status_code = 200
      @context.response.content_type = "text/event-stream"
      @context.response.headers["Cache-Control"] = "no-cache"
      @context.response.headers["Connection"] = "keep-alive"

      stream = EventStream.new(@context.response)
      yield stream
    end

    struct EventStream
      def initialize(@io : HTTP::Server::Response)
      end

      def send(data : String, event : String? = nil)
        @io << "event: " << event << "\n" if event
        data.each_line do |line|
          @io << "data: " << line << "\n"
        end
        @io << "\n"
        @io.flush
      end
    end
  end
end

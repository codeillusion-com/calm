module Calm
  abstract class Policy
    def initialize(@context : HTTP::Server::Context)
    end

    def index? : Bool
      false
    end

    def show? : Bool
      false
    end

    def new? : Bool
      false
    end

    def create? : Bool
      false
    end

    def edit? : Bool
      false
    end

    def update? : Bool
      false
    end

    def destroy? : Bool
      false
    end

    protected def current_user_id : Int32?
      @context.request.headers["X-Current-User-Id"]?.try(&.to_i?)
    end

    protected def logged_in? : Bool
      !current_user_id.nil?
    end

    protected def current_roles : Array(String)
      raw = @context.request.headers["X-Current-User-Roles"]? || ""
      raw.split(",").map(&.strip).reject(&.empty?)
    end

    protected def can?(role : String) : Bool
      roles = current_roles
      roles.includes?("admin") || roles.includes?(role)
    end
  end
end

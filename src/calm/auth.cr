require "jwt"

module Calm
  class Config
    class_property auth_token_secret : String = "super_secret_key"
    class_property auth_token_expiration : Int32 = 60
    class_property user_loader : (Int32 -> Calm::Authenticatable?)? = nil
  end

  module Auth
    def self.encode(user_id : Int32, roles : String = "") : String
      exp = (Time.utc + Config.auth_token_expiration.minutes).to_unix
      payload = {"user_id" => user_id, "roles" => roles, "exp" => exp}
      JWT.encode(payload, Config.auth_token_secret, JWT::Algorithm::HS256)
    end

    def self.decode(token : String) : Int32?
      uid, _roles = decode_session(token)
      uid
    end

    def self.decode_session(token : String) : Tuple(Int32?, String)
      payload, _header = JWT.decode(token, Config.auth_token_secret, JWT::Algorithm::HS256)
      uid = payload["user_id"]?.try(&.as_i?)
      roles = payload["roles"]?.try(&.as_s?) || ""
      {uid, roles}
    rescue ex
      puts "JWT DECODE ERROR: #{ex.message}"
      {nil, ""}
    end
  end

  module RoleAuthorizable
    def role_list : Array(String)
      (roles || "").split(",").map(&.strip).reject(&.empty?)
    end

    def can?(permission : String) : Bool
      list = role_list
      list.includes?("admin") || list.includes?(permission)
    end
  end
end

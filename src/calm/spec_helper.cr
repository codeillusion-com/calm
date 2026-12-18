require "spec"
require "http/request"
require "http/server/response"

module Calm
  module SpecHelper
    struct TestResponse
      getter status_code : Int32
      getter body : String
      getter headers : HTTP::Headers

      def initialize(@status_code, @body, @headers)
      end
    end

    def request(method : String, path : String, body : String? = nil, headers = HTTP::Headers.new) : TestResponse
      req = HTTP::Request.new(method.upcase, path, headers, body)
      io = IO::Memory.new
      res = HTTP::Server::Response.new(io)
      ctx = HTTP::Server::Context.new(req, res)

      Calm::Application.router.call(ctx)
      res.close

      TestResponse.new(res.status_code, io.to_s.split("\r\n\r\n", 2).last? || "", res.headers)
    end
  end
end

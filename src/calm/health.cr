require "json"

module Calm
  module Health
    alias CheckProc = -> NamedTuple(status: String, data: Hash(String, String))

    @@readiness_checks = Hash(String, CheckProc).new
    @@liveness_checks = Hash(String, CheckProc).new

    def self.add_readiness_check(name : String, &block : CheckProc)
      @@readiness_checks[name] = block
    end

    def self.add_liveness_check(name : String, &block : CheckProc)
      @@liveness_checks[name] = block
    end

    # Alapértelmezett ellenőrzések (PostgreSQL + Háttérfeladat-sor állapota)
    def self.register_defaults!
      add_readiness_check("database") do
        begin
          start = Time.monotonic
          Database.connection.scalar("SELECT 1")
          latency = (Time.monotonic - start).total_milliseconds.round(2)
          {status: "UP", data: {"latency_ms" => latency.to_s}}
        rescue ex
          {status: "DOWN", data: {"error" => ex.message || "DB connection failed"}}
        end
      end

      add_readiness_check("background_jobs") do
        begin
          stats = Job.stats
          # Ha túl sok (pl. > 100) hibás job gyűlt fel, figyelmeztet, de nem állítja le a webet
          {
            status: "UP",
            data:   {
              "pending" => stats[:pending].to_s,
              "running" => stats[:running].to_s,
              "failed"  => stats[:failed].to_s,
            },
          }
        rescue ex
          {status: "DOWN", data: {"error" => ex.message || "Job queue unreachable"}}
        end
      end
    end

    def self.check_live : {Int32, String}
      run_checks(@@liveness_checks)
    end

    def self.check_ready : {Int32, String}
      run_checks(@@readiness_checks)
    end

    def self.check_all : {Int32, String}
      combined = @@liveness_checks.merge(@@readiness_checks)
      run_checks(combined)
    end

    private def self.run_checks(checks : Hash(String, CheckProc)) : {Int32, String}
      overall_up = true
      results = checks.map do |name, proc|
        res = proc.call
        overall_up = false if res[:status] != "UP"
        {name: name, status: res[:status], data: res[:data]}
      end

      status_code = overall_up ? 200 : 503
      payload = {
        status: overall_up ? "UP" : "DOWN",
        checks: results,
      }.to_json

      {status_code, payload}
    end
  end
end

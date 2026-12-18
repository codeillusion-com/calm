require "atomic"

module Calm
  module Metrics
    @@start_time = Time.monotonic
    @@requests_total = Atomic(Int64).new(0)
    @@requests_5xx = Atomic(Int64).new(0)
    @@duration_ms_sum = Atomic(Int64).new(0)

    def self.record_request(status_code : Int32, duration_ms : Float64)
      @@requests_total.add(1)
      @@requests_5xx.add(1) if status_code >= 500
      @@duration_ms_sum.add(duration_ms.round.to_i64)
    end

    def self.to_prometheus : String
      uptime = (Time.monotonic - @@start_time).total_seconds.round(2)
      gc_stats = GC.stats
      job_stats = begin
        Job.stats
      rescue
        {pending: 0_i64, running: 0_i64, failed: 0_i64}
      end

      String.build do |io|
        io << "# HELP calm_uptime_seconds Application uptime in seconds\n"
        io << "# TYPE calm_uptime_seconds gauge\n"
        io << "calm_uptime_seconds #{uptime}\n\n"

        io << "# HELP calm_http_requests_total Total number of HTTP requests\n"
        io << "# TYPE calm_http_requests_total counter\n"
        io << "calm_http_requests_total #{@@requests_total.get}\n\n"

        io << "# HELP calm_http_requests_5xx_total Total number of 5xx HTTP errors\n"
        io << "# TYPE calm_http_requests_5xx_total counter\n"
        io << "calm_http_requests_5xx_total #{@@requests_5xx.get}\n\n"

        io << "# HELP calm_http_request_duration_ms_sum Total HTTP request duration in milliseconds\n"
        io << "# TYPE calm_http_request_duration_ms_sum counter\n"
        io << "calm_http_request_duration_ms_sum #{@@duration_ms_sum.get}\n\n"

        io << "# HELP calm_memory_heap_bytes Current Crystal GC heap size in bytes\n"
        io << "# TYPE calm_memory_heap_bytes gauge\n"
        io << "calm_memory_heap_bytes #{gc_stats.heap_size}\n\n"

        io << "# HELP calm_jobs_pending Number of pending background jobs\n"
        io << "# TYPE calm_jobs_pending gauge\n"
        io << "calm_jobs_pending #{job_stats[:pending]}\n\n"

        io << "# HELP calm_jobs_running Number of currently running background jobs\n"
        io << "# TYPE calm_jobs_running gauge\n"
        io << "calm_jobs_running #{job_stats[:running]}\n\n"

        io << "# HELP calm_jobs_failed Number of failed background jobs\n"
        io << "# TYPE calm_jobs_failed gauge\n"
        io << "calm_jobs_failed #{job_stats[:failed]}\n"
      end
    end
  end
end

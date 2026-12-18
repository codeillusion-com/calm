require "json"

module Calm
  abstract class Job
    @@registry = Hash(String, (String -> Nil)).new

    macro inherited
      Calm::Job.register({{@type.name.stringify}}) do |payload_json|
        job = {{@type}}.from_json(payload_json)
        job.perform
      end
    end

    def self.register(name : String, &handler : String -> Nil)
      @@registry[name] = handler
    end

    abstract def perform

    def enqueue(run_at : Time = Time.utc)
      Job.ensure_table!
      Database.connection.exec(
        "INSERT INTO calm_jobs (job_class, payload, status, run_at) VALUES ($1, $2, 'pending', $3)",
        self.class.name, self.to_json, run_at
      )
    end

    def self.ensure_table!
      Database.connection.exec(<<-SQL)
        CREATE TABLE IF NOT EXISTS calm_jobs (
          id SERIAL PRIMARY KEY,
          job_class VARCHAR(255) NOT NULL,
          payload TEXT NOT NULL,
          status VARCHAR(32) DEFAULT 'pending',
          attempts INTEGER DEFAULT 0,
          last_error TEXT,
          run_at TIMESTAMPTZ DEFAULT NOW(),
          created_at TIMESTAMPTZ DEFAULT NOW()
        )
      SQL
    end

    # Statisztika lekérdezése (CLI és Web UI számára)
    def self.stats : NamedTuple(pending: Int64, running: Int64, failed: Int64)
      ensure_table!
      pending = Database.connection.scalar("SELECT COUNT(*) FROM calm_jobs WHERE status = 'pending'").as(Int64)
      running = Database.connection.scalar("SELECT COUNT(*) FROM calm_jobs WHERE status = 'running'").as(Int64)
      failed = Database.connection.scalar("SELECT COUNT(*) FROM calm_jobs WHERE status = 'failed'").as(Int64)
      {pending: pending, running: running, failed: failed}
    end

    # Hibás feladatok listázása
    def self.failed_jobs(limit : Int32 = 20)
      ensure_table!
      results = [] of NamedTuple(id: Int32, job_class: String, attempts: Int32, last_error: String?, created_at: Time)
      sql = "SELECT id, job_class, attempts, last_error, created_at FROM calm_jobs WHERE status = 'failed' ORDER BY id DESC LIMIT $1"
      Database.connection.query(sql, limit) do |rs|
        rs.each do
          results << {
            id:         rs.read(Int32),
            job_class:  rs.read(String),
            attempts:   rs.read(Int32),
            last_error: rs.read(String?),
            created_at: rs.read(Time),
          }
        end
      end
      results
    end

    # Hibás feladatok újrapróbálása
    def self.retry_failed(id : Int32? = nil)
      ensure_table!
      if id
        Database.connection.exec("UPDATE calm_jobs SET status = 'pending', attempts = 0, last_error = NULL, run_at = NOW() WHERE id = $1", id)
      else
        Database.connection.exec("UPDATE calm_jobs SET status = 'pending', attempts = 0, last_error = NULL, run_at = NOW() WHERE status = 'failed'")
      end
    end

    # Hibás feladat(ok) törlése
    def self.delete_failed(id : Int32? = nil)
      ensure_table!
      if id
        Database.connection.exec("DELETE FROM calm_jobs WHERE id = $1", id)
      else
        Database.connection.exec("DELETE FROM calm_jobs WHERE status = 'failed'")
      end
    end

    def self.run_worker(poll_interval = 2.seconds)
      ensure_table!
      running = true

      stop_handler = ->(signal : Signal) do
        Log.info { "Worker received #{signal}, finishing current job..." }
        running = false
      end
      Signal::INT.trap(&stop_handler)
      Signal::TERM.trap(&stop_handler)

      Log.info { "Calm background worker started..." }
      while running
        process_next_job
        sleep poll_interval if running
      end

      Database.connection.close
      Log.info { "Worker stopped cleanly." }
    end

    private def self.process_next_job
      job_row : {Int32, String, String, Int32}? = nil

      Database.transaction do |tx|
        cnn = tx.connection
        row = cnn.query_one?(
          "SELECT id, job_class, payload, attempts FROM calm_jobs WHERE status = 'pending' AND run_at <= NOW() ORDER BY id ASC LIMIT 1 FOR UPDATE SKIP LOCKED",
          as: {Int32, String, String, Int32}
        )
        if row
          cnn.exec("UPDATE calm_jobs SET status = 'running', attempts = attempts + 1 WHERE id = $1", row[0])
          job_row = row
        end
      end

      return unless row = job_row
      id, job_class, payload, attempts = row

      begin
        if handler = @@registry[job_class]?
          handler.call(payload)
          Database.connection.exec("DELETE FROM calm_jobs WHERE id = $1", id)
        else
          raise "Unregistered job class: #{job_class}"
        end
      rescue ex
        new_attempts = attempts + 1
        next_status = new_attempts >= 3 ? "failed" : "pending"
        # Exponenciális várakozás újrapróbálkozás előtt (pl. 10s, 40s)
        backoff = (new_attempts ** 2) * 10
        Database.connection.exec(
          "UPDATE calm_jobs SET status = $1, last_error = $2, run_at = NOW() + ($3 || ' seconds')::interval WHERE id = $4",
          next_status, "#{ex.class}: #{ex.message}", backoff.to_s, id
        )
        Log.error { "Job ##{id} (#{job_class}) failed (attempt #{new_attempts}/3): #{ex.message}" }
      end
    end
  end
end

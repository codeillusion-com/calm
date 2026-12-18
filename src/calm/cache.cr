module Calm
  module Cache
    record Entry, value : String, expires_at : Time::Span

    @@store = Hash(String, Entry).new
    @@mutex = Mutex.new

    def self.fetch(key : String, expires_in : Time::Span = 60.seconds, &block : -> String) : String
      now = Time.monotonic
      @@mutex.synchronize do
        if entry = @@store[key]?
          return entry.value if entry.expires_at > now
          @@store.delete(key)
        end
      end

      fresh_value = yield
      @@mutex.synchronize do
        @@store[key] = Entry.new(fresh_value, now + expires_in)
      end
      fresh_value
    end

    def self.delete(key : String)
      @@mutex.synchronize { @@store.delete(key) }
    end

    def self.clear
      @@mutex.synchronize { @@store.clear }
    end
  end
end

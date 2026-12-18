module Calm
  class Config
    class_property database_url : String = ""
    class_property auth_token_secret : String = ""
    class_property auth_token_expiration : Int32 = 60

    def self.load_env(path : String = ".env")
      return unless File.exists?(path)

      File.each_line(path) do |line|
        clean = line.strip
        next if clean.empty? || clean.starts_with?('#')

        if idx = clean.index('=')
          key = clean[0...idx].strip
          val = clean[(idx + 1)..].strip.gsub(/^["']|["']$/, "")
          ENV[key] ||= val
        end
      end
    end
  end
end

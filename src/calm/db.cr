require "pg"

module Calm
  class Config
    class_property database_url : String = "postgres://postgres:postgres@localhost:5432/calm_dev"
  end

  class RecordNotFound < Exception
  end

  module Database
    @@db : DB::Database?

    def self.connection : DB::Database
      @@db ||= DB.open(Config.database_url)
    end

    abstract class Migration
      @@registry = [] of Migration

      abstract def up
      abstract def down

      macro inherited
        Calm::Database::Migration.register(new)
      end

      def self.register(m : Migration)
        @@registry << m
      end

      def self.all_migrations
        @@registry
      end

      protected def create_table(name : String, &block : TableBuilder -> Nil)
        builder = TableBuilder.new(name)
        yield builder
        Database.connection.exec("CREATE TABLE IF NOT EXISTS #{name} (id SERIAL PRIMARY KEY, #{builder.columns.join(", ")})")
        builder.post_statements.each do |sql|
          Database.connection.exec(sql)
        end
      end

      protected def drop_table(name : String)
        Database.connection.exec("DROP TABLE IF EXISTS #{name} CASCADE")
      end

      protected def add_index(table : String, column : Symbol | String, unique : Bool = false, name : String? = nil)
        add_index(table, [column], unique: unique, name: name)
      end

      protected def add_index(table : String, columns : Array(Symbol | String), unique : Bool = false, name : String? = nil)
        cols = columns.map(&.to_s)
        idx_name = name || "idx_#{table}_#{cols.join("_")}"
        unique_sql = unique ? "UNIQUE " : ""
        sql = "CREATE #{unique_sql}INDEX IF NOT EXISTS #{idx_name} ON #{table} (#{cols.join(", ")})"
        Calm::Database.connection.exec(sql)
      end

      protected def remove_index(table : String, column : Symbol | String, name : String? = nil)
        remove_index(table, [column], name: name)
      end

      protected def remove_index(table : String, columns : Array(Symbol | String), name : String? = nil)
        cols = columns.map(&.to_s)
        idx_name = name || "idx_#{table}_#{cols.join("_")}"
        Calm::Database.connection.exec("DROP INDEX IF EXISTS #{idx_name}")
      end
    end

    class TableBuilder
      getter columns = [] of String
      getter post_statements = [] of String

      def initialize(@table_name : String)
      end

      def string(name : String, null : Bool = true)
        @columns << "#{name} VARCHAR(255) #{null ? "" : "NOT NULL"}"
      end

      def integer(name : String, null : Bool = true)
        @columns << "#{name} INTEGER #{null ? "" : "NOT NULL"}"
      end

      def text(name : String)
        @columns << "#{name} TEXT"
      end

      def timestamps
        @columns << "created_at TIMESTAMPTZ DEFAULT NOW(), updated_at TIMESTAMPTZ DEFAULT NOW()"
      end

      def index(columns : Symbol | String | Array(Symbol | String), unique : Bool = false, name : String? = nil)
        cols = columns.is_a?(Array) ? columns.map(&.to_s) : [columns.to_s]
        idx_name = name || "idx_#{@table_name}_#{cols.join("_")}"
        unique_sql = unique ? "UNIQUE " : ""
        @post_statements << "CREATE #{unique_sql}INDEX IF NOT EXISTS #{idx_name} ON #{@table_name} (#{cols.join(", ")})"
      end
    end

    def self.migrate(migrations : Array(Migration))
      connection.exec("CREATE TABLE IF NOT EXISTS schema_migrations (version VARCHAR(255) PRIMARY KEY)")
      applied = connection.query_all("SELECT version FROM schema_migrations", as: String)

      migrations.each do |migration|
        version = migration.class.name
        next if applied.includes?(version)

        puts "Running migration: #{version}..."
        migration.up
        connection.exec("INSERT INTO schema_migrations (version) VALUES ($1)", version)
      end
      puts "All PostgreSQL migration is up to date!"
    end

    def self.transaction(&block : DB::Transaction -> Nil)
      connection.transaction do |tx|
        yield tx
      end
    end

    def self.rollback(migrations : Array(Migration), steps : Int32 = 1)
      applied = connection.query_all("SELECT version FROM schema_migrations ORDER BY version DESC LIMIT $1", steps, as: String)

      if applied.empty?
        puts "No migration to rollback."
        return
      end

      applied.each do |version|
        if migration = migrations.find { |m| m.class.name == version }
          puts "Migration rollback: #{version}..."
          migration.down
          connection.exec("DELETE FROM schema_migrations WHERE version = $1", version)
        end
      end
      puts "Rollback done!"
    end
  end
end

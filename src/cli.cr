require "file_utils"
require "http/client"
require "random/secure"
require "uri"

class CalmCLI
  PRESET_ASSETS = {
    "pico"     => {"pico.min.css", "https://" + "cdn.jsdelivr.net/npm/@picocss/pico@2/css/pico.min.css"},
    "htmx"     => {"htmx.min.js", "https://" + "cdn.jsdelivr.net/npm/htmx.org@2.0.11/dist/htmx.min.js"},
    "htmx4"    => {"htmx.min.js", "https://" + "cdn.jsdelivr.net/npm/htmx.org@4.0.2/dist/htmx.min.js"},
    "alpinejs" => {"alpine.min.js", "https://" + "cdn.jsdelivr.net/npm/alpinejs@3/dist/cdn.min.js"},
    "lucide"   => {"lucide.min.js", "https://" + "cdn.jsdelivr.net/npm/lucide@latest/dist/umd/lucide.min.js"},
  }

  def self.run(args : Array(String))
    case args[0]?
    when "init"          then init_project(args[1]?)
    when "assets:vendor" then vendor_assets(args[1]?)
    when "db:migrate"    then run_main_task("db:migrate")
    when "db:rollback"   then run_main_task("db:rollback")
    when "jobs:work"     then run_main_task("jobs:work")
    when "jobs:status"   then run_main_task("jobs:status")
    when "jobs:retry"    then run_main_task("jobs:retry")
    when "jobs:clear"    then run_main_task("jobs:clear")
    when "s", "server"   then start_server
    when "g", "generate"
      case args[1]?
      when "resource"
        name = args[2]?
        return print_help unless name
        generate_resource(name, args[3..]? || [] of String)
      when "migration"
        name = args[2]?
        return print_help unless name
        generate_migration(name)
      when "job"
        name = args[2]?
        return print_help unless name
        generate_job(name)
      when "roles"
        ts = Time.utc.to_s("%Y%m%d%H%M%S")
        Dir.mkdir_p("db/migrations")
        File.write("db/migrations/#{ts}_add_roles_to_users.cr", CalmTemplates.roles_migration)
        puts "Created db/migrations/#{ts}_add_roles_to_users.cr"
        puts "Next steps:"
        puts "  1. Run: ./bin/calm db:migrate"
        puts "  2. Include `Calm::RoleAuthorizable` and add `roles: String` to `User` mapping"
      when "menu"
        ts = Time.utc.to_s("%Y%m%d%H%M%S")
        Dir.mkdir_p("db/migrations")
        File.write("db/migrations/#{ts}_create_calm_menu_items.cr", CalmTemplates.menu_migration)
        puts "Created db/migrations/#{ts}_create_calm_menu_items.cr"
        puts "Next steps:"
        puts "  1. Run: ./bin/calm db:migrate"
        puts "  2. Mount routes in config/routes.cr:"
        puts "       get    \"/admin/menu\",                to: \"calm/menu#index\""
        puts "       get    \"/admin/menu/target_options\", to: \"calm/menu#target_options\""
        puts "       post   \"/admin/menu\",                to: \"calm/menu#create\""
        puts "       post   \"/admin/menu/reorder\",        to: \"calm/menu#reorder\""
        puts "       get    \"/admin/menu/:id/edit\",       to: \"calm/menu#edit\""
        puts "       patch  \"/admin/menu/:id\",            to: \"calm/menu#update\""
        puts "       delete \"/admin/menu/:id\",            to: \"calm/menu#destroy\""
        puts "  3. Call `render_menu` inside your navigation <ul> in ApplicationView!"
      else
        print_help
      end
    else
      print_help
    end
  end

  def self.generate_job(raw_name : String)
    snake_name = raw_name.downcase.gsub(/[^a-z0-9_]/, "_")
    snake_name = "#{snake_name}_job" unless snake_name.ends_with?("_job")
    class_name = snake_name.camelcase
    file_path = "app/jobs/#{snake_name}.cr"

    FileUtils.mkdir_p("app/jobs")
    File.write(file_path, CalmTemplates.job(class_name))
    puts "Created job: #{file_path}"
  end

  # --- 1. Projekt inicializálása ---
  def self.init_project(arg_name : String? = nil)
    if arg_name && !arg_name.empty? && !File.exists?("shard.yml") && File.basename(Dir.current) != arg_name
      Dir.mkdir_p(arg_name)
      Dir.cd(arg_name)
    end

    project_name = detect_project_name(arg_name)
    puts "Initializing Calm project: #{project_name}..."

    dirs = ["app/controllers", "app/models", "app/policies", "app/views", "app/jobs", "config", "db/migrations", "spec", "public"]
    FileUtils.mkdir_p(dirs)

    Dir.mkdir_p("public")
    write_if_missing("public/favicon.svg", CalmTemplates.favicon_svg)
    write_if_missing("shard.yml", CalmTemplates.shard_yml(project_name))
    write_if_missing("config/settings.cr", CalmTemplates.settings)
    write_if_missing("config/routes.cr", "Calm::Application.routes do\n  # get \"/\", to: \"posts#index\"\nend\n")
    write_if_missing("app/controllers/application_controller.cr", CalmTemplates.application_controller)
    write_if_missing("app/views/application_view.cr", CalmTemplates.application_view(project_name))
    write_if_missing("spec/spec_helper.cr", CalmTemplates.spec_helper)
    write_if_missing("main.cr", CalmTemplates.main_cr)
    write_if_missing("docker-compose.dev.yml", CalmTemplates.docker_compose_dev(project_name))
    write_if_missing("Dockerfile", CalmTemplates.dockerfile)
    write_if_missing("docker-compose.yml", CalmTemplates.docker_compose_prod(project_name))
    write_if_missing(".dockerignore", "bin/\nlib/\n.git/\n*.dwarf\n")
    write_if_missing(".gitignore", CalmTemplates.gitignore)
    write_if_missing(".env.example", CalmTemplates.env_example(project_name))
    write_if_missing(".env", CalmTemplates.env_example(project_name))

    %w(app/models app/policies app/jobs db/migrations).each do |dir|
      write_if_missing("#{dir}/.keep.cr", "# Keep directory")
    end

    puts "Done! Next: ./bin/calm g resource post title:string body:text"
  end

  # --- 2. Teljes REST + HTMX erőforrás generálása ---
  def self.generate_resource(raw_name : String, raw_fields : Array(String))
    singular = raw_name.downcase
    plural = "#{singular}s"
    class_name = singular.camelcase
    timestamp = Time.utc.to_s("%Y%m%d%H%M%S")
    fields = parse_fields(raw_fields)

    FileUtils.mkdir_p(["app/models", "app/controllers", "app/views", "app/policies", "db/migrations", "config", "spec"])

    File.write("app/models/#{singular}.cr", CalmTemplates.model(class_name, fields))
    File.write("db/migrations/#{timestamp}_create_#{plural}.cr", CalmTemplates.migration(class_name, plural, fields))
    File.write("app/policies/#{singular}_policy.cr", CalmTemplates.policy(class_name))
    File.write("app/views/#{plural}_view.cr", CalmTemplates.view(class_name, singular, plural, fields))
    File.write("app/controllers/#{plural}_controller.cr", CalmTemplates.controller(class_name, plural, fields))
    File.write("spec/#{plural}_spec.cr", CalmTemplates.spec(class_name, plural))

    append_routes(plural)
    puts "Generated #{class_name} (Model, Migration, Policy, View, Controller, Spec + Routes)"
  end

  def self.vendor_assets(target : String?)
    vendor_dir = File.join("public", "vendor")
    FileUtils.mkdir_p(vendor_dir)

    if target.nil?
      download_asset(PRESET_ASSETS["pico"][0], PRESET_ASSETS["pico"][1], vendor_dir)
      download_asset(PRESET_ASSETS["htmx"][0], PRESET_ASSETS["htmx"][1], vendor_dir)
    elsif preset = PRESET_ASSETS[target.downcase]?
      download_asset(preset[0], preset[1], vendor_dir)
    elsif target.starts_with?("http://") || target.starts_with?("https://")
      filename = File.basename(URI.parse(target).path)
      filename = "vendor_asset.js" if filename.empty?
      download_asset(filename, target, vendor_dir)
    else
      puts "Unknown asset: #{target}"
      puts "Usage: ./bin/calm assets:vendor [pico|htmx|alpinejs|lucide|<URL>]"
      exit 1
    end
  end

  private def self.download_asset(filename : String, url : String, dir : String, redirects : Int32 = 5)
    raise "Too many redirects: #{url}" if redirects <= 0

    HTTP::Client.get(url) do |response|
      if response.status.redirection? && (location = response.headers["Location"]?)
        next_url = location.starts_with?("http") ? location : URI.parse(url).resolve(location).to_s
        return download_asset(filename, next_url, dir, redirects - 1)
      end

      if response.success?
        dest = File.join(dir, filename)
        File.write(dest, response.body_io)
        puts "  Downloaded: #{dest}"
      else
        puts "  Error (#{response.status_code}): #{url}"
      end
    end
  end

  # --- 3. Önálló migráció generálása ---
  def self.generate_migration(raw_name : String)
    snake_name = raw_name.downcase.gsub(/[^a-z0-9_]/, "_")
    timestamp = Time.utc.to_s("%Y%m%d%H%M%S")
    file_path = "db/migrations/#{timestamp}_#{snake_name}.cr"

    FileUtils.mkdir_p("db/migrations")
    File.write(file_path, CalmTemplates.empty_migration(snake_name.camelcase))
    puts "Created migration: #{file_path}"
  end

  # --- 4. Szerver és Migráció futtatók ---
  private def self.run_main_task(task : String)
    return puts("Error: main.cr not found.") unless File.exists?("main.cr")
    status = Process.run("crystal", ["run", "main.cr", "--", task], output: STDOUT, error: STDERR)
    exit status.exit_code
  end

  private def self.start_server
    return puts("Error: main.cr not found.") unless File.exists?("main.cr")

    puts "Starting Calm server with built-in live-reload..."
    last_mtime = latest_source_mtime
    proc = build_and_spawn(nil)

    loop do
      sleep 0.5.seconds
      current_mtime = latest_source_mtime
      if current_mtime > last_mtime
        last_mtime = current_mtime
        puts "\nFile changed! Rebuilding..."
        proc = build_and_spawn(proc)
      end
    end
  end

  private def self.build_and_spawn(old_proc : Process?) : Process?
    Dir.mkdir_p("bin")
    build = Process.run("crystal", ["build", "main.cr", "-o", "bin/dev_server"], output: STDOUT, error: STDERR)

    unless build.success?
      puts "Build failed. Keeping previous server running..."
      return old_proc
    end

    if p = old_proc
      p.terminate
      p.wait
    end

    Process.new("./bin/dev_server", output: STDOUT, error: STDERR)
  end

  private def self.latest_source_mtime : Time
    files = Dir.glob(["main.cr", "app/**/*.cr", "config/**/*.cr", ".env"])
    files.max_of? { |f| File.info(f).modification_time } || Time.unix(0)
  end

  # --- Segédfüggvények ---
  private def self.parse_fields(raw_fields : Array(String)) : Array({String, String, String})
    return [{"name", "String", "string"}] if raw_fields.empty?
    raw_fields.map do |f|
      parts = f.split(":")
      fname = parts[0]
      ftype = parts[1]? || "string"
      cr_type = (ftype == "int" || ftype == "integer") ? "Int32" : "String"
      {fname, cr_type, ftype}
    end
  end

  private def self.append_routes(plural : String)
    routes_file = "config/routes.cr"
    block = <<-CR

      get    "/#{plural}",          to: "#{plural}#index"
      get    "/#{plural}/new",      to: "#{plural}#new"
      get    "/#{plural}/:id",      to: "#{plural}#show"
      get    "/#{plural}/:id/edit", to: "#{plural}#edit"
      post   "/#{plural}",          to: "#{plural}#create"
      patch  "/#{plural}/:id",      to: "#{plural}#update"
      delete "/#{plural}/:id",      to: "#{plural}#destroy"
    CR

    if File.exists?(routes_file)
      content = File.read(routes_file)
      return if content.includes?(%("/#{plural}"))
      File.write(routes_file, content.sub(/end\s*\z/, "#{block}\nend\n"))
    else
      File.write(routes_file, "Calm::Application.routes do#{block}\nend\n")
    end
  end

  private def self.detect_project_name(arg_name : String?) : String
    return arg_name if arg_name && !arg_name.empty?
    if File.exists?("shard.yml") && (m = File.read("shard.yml").match(/^name:\s*([a-zA-Z0-9_-]+)/m))
      return m[1]
    end
    File.basename(Dir.current).downcase.gsub(/[^a-z0-9_]/, "_")
  end

  private def self.write_if_missing(path : String, content : String)
    return if File.exists?(path)
    File.write(path, content)
    puts "  Created: #{path}"
  end

  def self.print_help
    puts <<-TXT
    Calm CLI Commands:
      calm init [project_name]                  Initialize a new Calm project
      calm assets:vendor [asset_name]           Downloads css or js assets
      calm g resource <name> [field:type ...]   Generate full REST + HTMX resource + Spec
      calm g migration <name>                   Generate a standalone migration
      calm g job <name>                         Generate a background job
      calm g menu                               Generate migration for the built-in nested menu builder
      calm g roles                              Generate migration to add user roles for RBAC
      calm jobs:work                            Start the background job worker process
      calm jobs:status                          Background job status
      calm jobs:retry                           Retry running failed jobs
      calm jobs:clear                           Delete all failed jobs
      calm db:migrate                           Run pending migrations
      calm db:rollback                          Rollback the last migration
      calm s | server                           Start the server
    TXT
  end
end

# --- Különválasztott fájlsablonok ---
module CalmTemplates
  extend self

  def favicon_svg : String
    <<-SVG
    <svg xmlns="http://w3.org" viewBox="0 0 64 64">
      <rect width="64" height="64" rx="16" fill="#0f766e"/>
      <path d="M42 22a13 13 0 1 0 0 20" fill="none" stroke="#ffffff" stroke-width="6" stroke-linecap="round"/>
      <path d="M18 48q7-4 14 0t14 0" fill="none" stroke="#99f6e4" stroke-width="3.5" stroke-linecap="round"/>
    </svg>
    SVG
  end

  def shard_yml(project_name : String) : String
    "name: #{project_name}\nversion: 0.1.0\n\ndependencies:\n  calm:\n    github: codeillusion-com/calm\n"
  end

  def settings : String
    <<-CR
    Calm::Config.database_url = ENV["DATABASE_URL"]
    Calm::Config.auth_token_secret = ENV["AUTH_TOKEN_SECRET"]
    Calm::Config.auth_token_expiration = ENV["AUTH_TOKEN_EXPIRATION"]?.try(&.to_i?) || 60
    CR
  end

  def main_cr : String
    <<-CR
    require "calm"
    require "./config/settings"

    require "./app/models/*"
    require "./db/migrations/*"

    require "./app/jobs/*"
    require "./app/policies/*"
    require "./app/views/*"
    require "./app/controllers/*"
    require "./config/routes"

    if ARGV.includes?("db:migrate")
      Calm::Database.migrate(Calm::Database::Migration.all_migrations)
      exit 0
    end

    if ARGV.includes?("db:rollback")
      Calm::Database.rollback(Calm::Database::Migration.all_migrations)
      exit 0
    end

    if ARGV.includes?("jobs:work")
      Calm::Job.run_worker
      exit 0
    end

    if ARGV.includes?("jobs:status")
      s = Calm::Job.stats
      puts "=== Calm Jobs Status ==="
      puts "Pending: \#{s[:pending]} | Running: \#{s[:running]} | Failed: \#{s[:failed]}"
      Calm::Job.failed_jobs.each do |j|
        puts "  #\#{j[:id]} [\#{j[:job_class]}] (\#{j[:attempts]} attempts): \#{j[:last_error]}"
      end
      exit 0
    end

    if ARGV.includes?("jobs:retry")
      Calm::Job.retry_failed
      puts "All failed jobs requeued!"
      exit 0
    end

    if ARGV.includes?("jobs:clear")
      Calm::Job.delete_failed
      puts "All failed jobs deleted!"
      exit 0
    end

    host = ENV["HOST"]? || "127.0.0.1"
    port = ENV["PORT"]?.try(&.to_i?) || 3000
    Calm::Application.run(host: host, port: port)
    CR
  end

  def roles_migration : String
    <<-CR
    class AddRolesToUsers < Calm::Database::Migration
      def up
        Calm::Database.connection.exec("ALTER TABLE users ADD COLUMN IF NOT EXISTS roles VARCHAR(255) DEFAULT ''")
      end

      def down
        Calm::Database.connection.exec("ALTER TABLE users DROP COLUMN IF EXISTS roles")
      end
    end
    CR
  end

  def job(class_name : String) : String
    <<-CR
    class #{class_name} < Calm::Job
      include JSON::Serializable

      def initialize(@payload : String = "")
      end

      def perform
        Log.info { "Executing #{class_name} with payload: \#{@payload}" }
      end
    end
    CR
  end

  def menu_migration : String
    <<-CR
      class CreateCalmMenuItems < Calm::Database::Migration
        def up
          create_table "calm_menu_items" do |t|
            t.integer "parent_id"
            t.string "label", null: false
            t.string "item_type", null: false
            t.string "url"
            t.string "target_type"
            t.integer "target_id"
            t.integer "position", null: false
            t.timestamps
            t.index :parent_id
            t.index :position
          end
        end

        def down
          drop_table "calm_menu_items"
        end
      end
      CR
  end

  def gitignore : String
    <<-GIT
    /lib/
    /bin/
    /.shards/
    /server
    *.dwarf
    .env
    .env.*
    !.env.example
    *.log
    .DS_Store
    GIT
  end

  def env_example(project_name : String) : String
    <<-ENV
    DATABASE_URL=postgres://postgres:postgres@localhost:5432/#{project_name}_dev
    AUTH_TOKEN_SECRET=#{Random::Secure.hex(32)}
    AUTH_TOKEN_EXPIRATION=60
    HOST=127.0.0.1
    PORT=3000
    ENV
  end

  def application_controller : String
    <<-CR
      class ApplicationController < Calm::Controller
        {% if parse_type("User").resolve? %}
          @current_user : User?
          @current_user_loaded = false

          def current_user : User?
            return @current_user if @current_user_loaded
            @current_user_loaded = true

            if uid = current_user_id
              @current_user = User.find(uid)
            end
            @current_user
          end
        {% end %}
      end
      CR
  end

  def application_view(project_name : String) : String
    <<-CR
    class ApplicationView < Calm::View
      def layout(content : String)
        html(lang: "en") do
          head do
            meta(charset: "utf-8")
            meta(name: "viewport", content: "width=device-width, initial-scale=1")
            title "#{project_name.camelcase}"
            stylesheet_link_tag "/vendor/pico.min.css"
            javascript_include_tag "/vendor/htmx.min.js"
          end
          body do
            header(class: "container") do
              nav do
                ul { li { a("#{project_name.camelcase}", href: "/") } }
                ul do
                  if @current_user
                    li { a("Sign Out", href: "/logout") }
                  else
                    li { a("Sign In", href: "/login") }
                  end
                end
              end
            end
            main(class: "container") do
              if f = @flash
                if msg = f[:notice]
                  div(style: "display: flex; justify-content: space-between; align-items: center; padding: 0.75rem 1rem; background: #d4edda; color: #155724; border-radius: 6px; margin-bottom: 1rem;") do
                    span(msg)
                    button("×", type: "button", onclick: "this.parentElement.remove()", style: "background: none; border: none; color: inherit; font-size: 1.25rem; line-height: 1; cursor: pointer; padding: 0; margin: 0; width: auto;")
                  end
                end
                if err = f[:alert]
                  div(style: "display: flex; justify-content: space-between; align-items: center; padding: 0.75rem 1rem; background: #f8d7da; color: #721c24; border-radius: 6px; margin-bottom: 1rem;") do
                    span(err)
                    button("×", type: "button", onclick: "this.parentElement.remove()", style: "background: none; border: none; color: inherit; font-size: 1.25rem; line-height: 1; cursor: pointer; padding: 0; margin: 0; width: auto;")
                  end
                end
              end

              raw content
            end
          end
        end
      end
    end
    CR
  end

  def model(class_name : String, fields) : String
    mapping_str = fields.map { |n, cr, _| "#{n}: #{cr}" }.join(", ")
    req_fields = fields.map { |n, _, _| ":#{n}" }.join(", ")
    belongs = fields.compact_map { |n, _, _| n.ends_with?("_id") ? "  belongs_to :#{n.sub(/_id$/, "")}" : nil }.join("\n")

    lines = ["  mapping({ #{mapping_str} })", "  validates_presence_of [#{req_fields}]", belongs].reject(&.empty?).join("\n")
    "class #{class_name} < Calm::Model\n#{lines}\nend\n"
  end

  def migration(class_name : String, plural : String, fields) : String
    cols = fields.map do |n, _, db_t|
      m = db_t == "text" ? "text" : ((db_t == "int" || db_t == "integer") ? "integer" : "string")
      "      t.#{m} \"#{n}\""
    end.join("\n")

    indexes = fields.compact_map do |n, _, _|
      n.ends_with?("_id") ? "      t.index :#{n}" : nil
    end.join("\n")

    body_lines = [cols, "      t.timestamps", indexes].reject(&.empty?).join("\n")

    <<-CR
      class Create#{class_name}s < Calm::Database::Migration
        def up
          create_table "#{plural}" do |t|
      #{body_lines}
          end
        end

        def down
          drop_table "#{plural}"
        end
      end
      CR
  end

  def empty_migration(class_name : String) : String
    <<-CR
    class #{class_name} < Calm::Database::Migration
      def up
      end

      def down
      end
    end
    CR
  end

  def policy(class_name : String) : String
    <<-CR
    class #{class_name}Policy < Calm::Policy
      def index?; true; end
      def show?; true; end
      def new?; logged_in?; end
      def create?; logged_in?; end
      def edit?; logged_in?; end
      def update?; logged_in?; end
      def destroy?; logged_in?; end
    end
    CR
  end

  def view(class_name : String, singular : String, plural : String, fields) : String
    form_fields = fields.map { |n, _, db_t| db_t == "text" ? "      f.text_area :#{n}" : "      f.text_field :#{n}" }.join("\n")
    edit_fields = fields.map { |n, _, db_t| db_t == "text" ? "        f.text_area :#{n}" : "        f.text_field :#{n}" }.join("\n")
    display = fields.map { |n, _, _| "\#{item.#{n}}" }.join(" - ")

    <<-CR
    class #{class_name}sView < Calm::View
      def index(items : Array(#{class_name}))
        h1 "#{class_name}s"
        a("+ New #{class_name}", href: "/#{plural}/new")

        form_for(#{class_name}.new, url: "/#{plural}", htmx_target: "##{plural}-list", htmx_swap: "afterbegin") do |f|
    #{form_fields}
          f.submit "Save"
        end

        ul(id: "#{plural}-list") { items.each { |item| item_row(item) } }
      end

      def new_page
        a("← Back", href: "/#{plural}")
        h1 "New #{class_name}"
        form_for(#{class_name}.new, url: "/#{plural}") do |f|
    #{form_fields}
          f.submit "Create"
        end
      end

      def show(item : #{class_name})
        a("← Back", href: "/#{plural}")
        h1 "#{class_name} #\#{item.id}"
        p "#{display}"
      end

      def item_row(item : #{class_name})
        li(id: "#{singular}-\#{item.id}") do
          a("#{display} ", href: "/#{plural}/\#{item.id}")
          button("Edit", class: "outline", hx_get: "/#{plural}/\#{item.id}/edit", hx_target: "##{singular}-\#{item.id}", hx_swap: "outerHTML")
          button("Delete", class: "secondary outline", hx_delete: "/#{plural}/\#{item.id}", hx_target: "##{singular}-\#{item.id}", hx_swap: "outerHTML", hx_headers: %({"X-CSRF-Token": "\#{@ui.csrf_token}"}))
        end
      end

      def edit_form(item : #{class_name})
        li(id: "#{singular}-\#{item.id}") do
          form_for(item, url: "/#{plural}/\#{item.id}", htmx_target: "##{singular}-\#{item.id}") do |f|
    #{edit_fields}
            f.submit "Update"
          end
        end
      end
    end
    CR
  end

  def controller(class_name : String, plural : String, fields) : String
    assigns = fields.map { |n, cr, _| "#{n}: params.#{cr == "Int32" ? "int" : "string"}(\"#{n}\")" }.join(", ")
    updates = fields.map { |n, cr, _| "    item.#{n} = params.#{cr == "Int32" ? "int" : "string"}(\"#{n}\")" }.join("\n")

    <<-CR
    class #{class_name}sController < ApplicationController
      def index
        render(#{class_name}sView) { |v| v.index(#{class_name}.all) }
      end

      def show
        item = #{class_name}.find!(params.int("id"))
        render(#{class_name}sView) { |v| v.show(item) }
      end

      def new
        render(#{class_name}sView) { |v| v.new_page }
      end

      def create
        item = #{class_name}.new(#{assigns})
        if item.save
          if context.request.headers["HX-Request"]? == "true"
            fragment(#{class_name}sView) { |v| v.item_row(item) }
          else
            redirect_to "/#{plural}", notice: "#{class_name} created."
          end
        else
          render_html("Invalid data", 422)
        end
      end

      def edit
        item = #{class_name}.find!(params.int("id"))
        fragment(#{class_name}sView) { |v| v.edit_form(item) }
      end

      def update
        item = #{class_name}.find!(params.int("id"))
    #{updates}
        if item.save
          fragment(#{class_name}sView) { |v| v.item_row(item) }
        else
          render_html("Invalid data", 422)
        end
      end

      def destroy
        #{class_name}.find!(params.int("id")).destroy
        render_html("")
      end
    end
    CR
  end

  def spec_helper : String
    <<-CR
    require "spec"
    require "../main"
    require "calm/spec_helper"
    CR
  end

  def spec(class_name : String, plural : String) : String
    <<-CR
    require "./spec_helper"

    describe "#{class_name}s" do
      include Calm::SpecHelper

      it "renders the index page" do
        res = request("GET", "/#{plural}")
        res.status_code.should eq(200)
      end
    end
    CR
  end

  def docker_compose_dev(project_name : String) : String
    <<-YAML
    services:
      db:
        image: postgres:16-alpine
        restart: unless-stopped
        environment:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
          POSTGRES_DB: #{project_name}_dev
        ports:
          - "5432:5432"
        volumes:
          - pgdata_dev:/var/lib/postgresql/data

    volumes:
      pgdata_dev:
    YAML
  end

  def dockerfile : String
    <<-DOCKER
    FROM crystallang/crystal:1.22-alpine AS builder

    WORKDIR /app
    COPY shard.yml shard.lock* ./
    RUN shards install --production

    COPY . .
    RUN crystal build main.cr -o /app/server --release --no-debug

    FROM alpine:3.21

    RUN apk add --no-cache \\
        libpq \\
        openssl \\
        pcre2 \\
        gc \\
        libevent \\
        gmp \\
        tzdata \\
        curl

    WORKDIR /app
    COPY --from=builder /app/server /app/server
    COPY --from=builder /app/public ./public

    EXPOSE 3000

    CMD ["/app/server"]
    DOCKER
  end

  def docker_compose_prod(project_name : String) : String
    prod_secret = Random::Secure.hex(32)
    <<-YAML
    services:
      db:
        image: postgres:16-alpine
        restart: unless-stopped
        environment:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
          POSTGRES_DB: #{project_name}_prod
        volumes:
          - pgdata_prod:/var/lib/postgresql/data
        healthcheck:
          test: ["CMD-SHELL", "pg_isready -U postgres"]
          interval: 5s
          timeout: 5s
          retries: 5

      web:
        build: .
        restart: unless-stopped
        ports:
          - "3000:3000"
        environment:
          DATABASE_URL: postgres://postgres:postgres@db:5432/#{project_name}_prod
          AUTH_TOKEN_SECRET: #{prod_secret}
          HOST: 0.0.0.0
          PORT: 3000
        depends_on:
          db:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "curl", "-f", "http://localhost:3000/q/health/live"]
          interval: 10s
          timeout: 3s
          retries: 3

      worker:
        build: .
        restart: unless-stopped
        command: ["/app/server", "jobs:work"]
        environment:
          DATABASE_URL: postgres://postgres:postgres@db:5432/#{project_name}_prod
          AUTH_TOKEN_SECRET: #{prod_secret}
        depends_on:
          db:
            condition: service_healthy

    volumes:
      pgdata_prod:
    YAML
  end
end

CalmCLI.run(ARGV)

# Calm

**Calm** is a minimal, ultra-fast, hypermedia-driven micro web framework written in **Crystal**. Built on compile-time macros, a native Crystal HTML DSL, **HTMX**, **Radix tree routing**, and **PostgreSQL**—with zero template files and minimal boilerplate.

## Key Features

* **Fast Radix-Tree Routing:** O(1)-like route matching powered by `radix` with native `:param` and namespace extraction, plus automatic `404` handling via `Model.find!`.
* **Production-Ready HTTP Server & Observability:** Built-in **Graceful Shutdown** (`SIGINT` / `SIGTERM`), structured **Request Logging** with `X-Request-Id`, static asset serving (`public/`), **Server-Sent Events (SSE)**, SmallRye-style **Health Checks** (`/q/health/live`, `/q/health/ready`), and **Prometheus / Grafana Metrics** (`/q/metrics`).
* **Type-Safe Crystal HTML DSL + HTMX:** Write HTML directly in Crystal (including all void tags like `hr`, `br`, `img`, plus `hgroup`), `form_for` builders, `@current_path` route inspection, and automatic **Flash messages** (`notice` / `alert`). HTMX requests automatically return HTML fragments without full page reloads.
* **Zero-Config Local Asset Vendoring & Cache-Busting:** Download frontend libraries locally into `public/vendor/` via `./bin/calm assets:vendor` (no Node.js or bundler required), and serve them with automatic `mtime` cache-busting (`stylesheet_link_tag`, `javascript_include_tag`) and immutable `Cache-Control` headers.
* **One-Line ORM, Associations & Safe SQL:** The `mapping({...})` macro generates parameterized PostgreSQL queries (`all`, `find`, `find!`, `where`, `search`, `paginate`, `count`, `save`, `destroy`), chainable queries (`Model.query`), `belongs_to` / `has_many` associations, transactions, and compile-time column allowlisting to prevent SQL injection.
* **PostgreSQL-Backed Background Jobs:** Dedicated background worker (`Calm::Job`) using `FOR UPDATE SKIP LOCKED` with automatic retries, CLI monitoring, and a built-in HTMX `/admin/jobs` dashboard (no Redis required).
* **Built-in Security & Testing:** Automatic **CSRF protection** on all forms, **JWT** authentication (`Authorization: Bearer` headers and `HttpOnly` cookies), typed `Params`, convention-based `Policy` authorization, zero-dependency `.env` loading, and a fast HTTP request simulator (`Calm::SpecHelper`) for `crystal spec`.
* **Full-Stack CLI & Docker Scaffolding:** Scaffold projects (including `.env`, `.gitignore`, `Dockerfile`, `docker-compose.dev.yml`, and `docker-compose.yml`), full REST + HTMX resources, migrations, background jobs, and specs from `./bin/calm`.
* **Fast Radix-Tree Routing:** O(1)-like route matching powered by `radix` with native `:param` and namespace extraction, plus automatic `404` handling via `Model.find!`.
* **Production-Ready HTTP Server, Caching & Observability:** Built-in **Graceful Shutdown** (`SIGINT` / `SIGTERM`), structured **Request Logging** with `X-Request-Id`, static asset serving (`public/`), **Server-Sent Events (SSE)**, thread-safe in-memory **TTL Caching** (`Calm::Cache`), SmallRye-style **Health Checks** (`/q/health/live`, `/q/health/ready`), and **Prometheus / Grafana Metrics** (`/q/metrics`).
* **Built-In CMS Tools (`Calm::Menu` & `rich_text_editor`):** Polymorphic nested drag-and-drop navigation builder (`/admin/menu`) with inline HTMX editing, plus a zero-config WYSIWYG rich text editor helper with automatic XSS sanitization.

---

## Installation & Quick Start

### 1. Add Calm to your `shard.yml`
```yaml
name: my_app
version: 0.1.0

dependencies:
  calm:
    github: codeillusion-com/calm # or path: ../calm
```

### 2. Install & Initialize
```bash
shards install
./bin/calm init
```

This creates `.env` (ignored by Git) and `.env.example` with a generated secret key and local database URL:

```env
DATABASE_URL=postgres://postgres:postgres@localhost:5432/my_app_dev
AUTH_TOKEN_SECRET=your_generated_hex_secret
AUTH_TOKEN_EXPIRATION=60
HOST=127.0.0.1
PORT=3000
```

### 3. Start PostgreSQL (Development)
Start the generated development PostgreSQL container:

```bash
docker compose -f docker-compose.dev.yml up -d
```

### 4. Generate a Resource, Migrate & Run
```bash
./bin/calm g resource post user_id:integer title:string body:text
./bin/calm db:migrate
./bin/calm s
```

---

## Production Deployment with Docker

`./bin/calm init` generates a multi-stage `Dockerfile` (producing a ~15 MB Alpine binary) and a `docker-compose.yml` running PostgreSQL, the web server (with `/q/health/live` healthchecks), and the dedicated background job worker:

```bash
docker compose up -d --build
docker compose exec web /app/server db:migrate
```

---

## CLI Commands

```text
./bin/calm init [project_name]                  Initialize a new Calm project (+ .env & Docker files)
./bin/calm g resource <name> [field:type ...]   Generate Model, Migration, Policy, View, Controller, Spec & Routes
./bin/calm g migration <name>                   Generate a standalone database migration
./bin/calm g job <name>                         Generate a background job class
./bin/calm assets:vendor [name|url]             Download CSS/JS vendor assets locally (defaults to Pico.css + HTMX)
./bin/calm db:migrate                           Run pending PostgreSQL migrations
./bin/calm db:rollback                          Rollback the last applied migration
./bin/calm jobs:work                            Start the background job worker process
./bin/calm jobs:status                          Inspect pending, running, and failed jobs
./bin/calm jobs:retry                           Requeue all failed jobs
./bin/calm jobs:clear                           Delete all failed jobs
./bin/calm g menu                               Generate migration for the built-in nested menu builder
./bin/calm g roles                              Generate migration to add user roles for RBAC
./bin/calm s | server                           Start the dev server with built-in zero-downtime live-reload
```

---

## Observability Endpoints

* `GET /q/health/live` — Liveness probe (`200 OK` when the Crystal HTTP process is responsive).
* `GET /q/health/ready` — Readiness probe (`200 OK` or `503 Service Unavailable`), verifying PostgreSQL connectivity (`SELECT 1`), background job queue status, and custom checks registered via `Calm::Health.add_readiness_check`.
* `GET /q/health` — Combined liveness and readiness report.
* `GET /q/metrics` — Prometheus / Grafana scrape endpoint exposing uptime, HTTP request counters, latency sums, Crystal GC heap usage, and background job queue gauges.

---

## Quick Example

### Models, Controllers & Views
```crystal
# app/models/post.cr
class Post < Calm::Model
  mapping({ user_id: Int32, title: String, body: String })
  validates_presence_of [:user_id, :title, :body]
  belongs_to :user
  has_many :comments
end

# app/controllers/posts_controller.cr
class PostsController < ApplicationController
  def show
    post = Post.find!(params.int("id")) # Automatically returns 404 if missing
    render(PostsView) { |v| v.show(post, post.comments) }
  end

  def create
    post = Post.new(user_id: current_user_id, title: params.string("title"), body: params.string("body"))
    if post.save
      redirect_to "/posts", notice: "Post published!"
    else
      redirect_to "/posts/new", alert: "All fields are required."
    end
  end
end
```

### Background Jobs & Testing
```crystal
# app/jobs/welcome_email_job.cr
class WelcomeEmailJob < Calm::Job
  include JSON::Serializable

  def initialize(@email : String)
  end

  def perform
    Log.info { "Sending welcome email to #{@email}..." }
  end
end

# Enqueue from any controller:
WelcomeEmailJob.new("user@example.com").enqueue

# spec/posts_spec.cr
require "./spec_helper"

describe "Posts" do
  include Calm::SpecHelper

  it "renders the index page" do
    res = request("GET", "/posts")
    res.status_code.should eq(200)
  end
end
```

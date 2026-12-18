require "./view"
require "./controller"

module Calm
  class JobsView < View
    def dashboard(stats, failed_jobs)
      h1 "Background Jobs"

      # Élő statisztika kártyák (5 másodpercenként frissül HTMX-szel)
      div(class: "grid", hx_get: "/admin/jobs", hx_trigger: "every 5s", hx_select: ".grid", hx_swap: "outerHTML") do
        article { h3 "Pending"; p stats[:pending].to_s }
        article { h3 "Running"; p stats[:running].to_s }
        article { h3 "Failed"; p stats[:failed].to_s }
      end

      unless failed_jobs.empty?
        div(style: "display: flex; justify-content: space-between; align-items: center;") do
          h2 "Failed Jobs"
          div do
            button("Retry All", hx_post: "/admin/jobs/retry", hx_target: "body", hx_headers: %({"X-CSRF-Token": "#{@ui.csrf_token}"}))
            button("Delete All", class: "secondary outline", style: "margin-left: 0.5rem;", hx_delete: "/admin/jobs", hx_target: "body", hx_confirm: "Delete all failed jobs?", hx_headers: %({"X-CSRF-Token": "#{@ui.csrf_token}"}))
          end
        end

        failed_jobs.each do |job|
          article(id: "job-#{job[:id]}") do
            header do
              strong "##{job[:id]} — #{job[:job_class]}"
              span " (Attempts: #{job[:attempts]})"
            end
            p(style: "color: #c92a2a; font-family: monospace;") { job[:last_error] || "Unknown error" }
            footer do
              button("Retry", class: "outline", hx_post: "/admin/jobs/#{job[:id]}/retry", hx_target: "#job-#{job[:id]}", hx_swap: "outerHTML", hx_headers: %({"X-CSRF-Token": "#{@ui.csrf_token}"}))
              button("Delete", class: "secondary outline", style: "margin-left: 0.5rem;", hx_delete: "/admin/jobs/#{job[:id]}", hx_target: "#job-#{job[:id]}", hx_swap: "outerHTML", hx_confirm: "Delete this job?", hx_headers: %({"X-CSRF-Token": "#{@ui.csrf_token}"}))
            end
          end
        end
      end
    end
  end

  class JobsController < Controller
    def index
      render(JobsView) { |v| v.dashboard(Job.stats, Job.failed_jobs) }
    end

    def retry_all
      Job.retry_failed
      redirect_to "/admin/jobs"
    end

    def retry_one
      Job.retry_failed(params.int("id"))
      render_html("")
    end

    def delete_all
      Job.delete_failed
      redirect_to "/admin/jobs"
    end

    def delete_one
      Job.delete_failed(params.int("id"))
      render_html("")
    end
  end
end

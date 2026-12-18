require "json"
require "./model"
require "./view"
require "./controller"

module Calm
  module Menu
    record TargetOption, id : Int32, title : String, url : String

    @@loaders = Hash(String, -> Array(TargetOption)).new

    def self.register(type_name : String, &block : -> Array(TargetOption))
      @@loaders[type_name] = block
    end

    def self.registered_types : Array(String)
      @@loaders.keys
    end

    def self.options_for(type_name : String) : Array(TargetOption)
      if loader = @@loaders[type_name]?
        loader.call
      else
        [] of TargetOption
      end
    end

    def self.resolve_url(type_name : String?, target_id : Int32?) : String
      return "#" unless type_name && target_id
      options_for(type_name).find { |o| o.id == target_id }.try(&.url) || "#"
    end
  end

  class MenuItem < Calm::Model
    def self.table_name : String
      "calm_menu_items"
    end

    mapping({
      parent_id:   Int32,
      label:       String,
      item_type:   String,
      url:         String,
      target_type: String,
      target_id:   Int32,
      position:    Int32,
    })

    validates_presence_of [:label, :item_type]

    def self.roots : Array(MenuItem)
      all.select { |m| m.parent_id.nil? }.sort_by { |m| m.position || 0 }
    end

    def children : Array(MenuItem)
      return [] of MenuItem unless my_id = @id
      MenuItem.where({"parent_id" => my_id}).sort_by { |m| m.position || 0 }
    end

    def resolved_url : String
      if item_type == "internal"
        Calm::Menu.resolve_url(target_type, target_id)
      else
        url.presence || "#"
      end
    end
  end

  class MenuPolicy < Calm::Policy
    def index? : Bool
      can?("menu")
    end

    def create? : Bool
      can?("menu")
    end

    def edit? : Bool
      can?("menu")
    end

    def update? : Bool
      can?("menu")
    end

    def destroy? : Bool
      can?("menu")
    end

    def reorder? : Bool
      can?("menu")
    end

    def target_options? : Bool
      can?("menu")
    end
  end

  class MenuController < Calm::Controller
    struct ReorderNode
      include JSON::Serializable
      getter id : Int32
      getter parent_id : Int32?
      getter position : Int32
    end

    private def authorize_admin! : Bool
      unless can?("menu")
        render_html("403 - Forbidden", 403)
        return false
      end
      true
    end

    def index
      return unless authorize_admin!
      render(MenuView) { |v| v.index(MenuItem.roots) }
    end

    def create
      return unless authorize_admin!
      next_pos = (MenuItem.all.max_of? { |m| m.position || 0 } || 0) + 1
      item = MenuItem.new(
        parent_id: params.int?("parent_id"),
        label: params.string("label"),
        item_type: params.string("item_type", "link"),
        url: params.string("url"),
        target_type: params.string("target_type"),
        target_id: params.int?("target_id"),
        position: next_pos
      )

      if item.save
        fragment(MenuView) { |v| v.tree_item(item) }
      else
        render_html("Label and type are required!", 422)
      end
    end

    def edit
      return unless authorize_admin!
      item = MenuItem.find!(params.int("id"))
      fragment(MenuView) { |v| v.edit_form(item) }
    end

    def update
      return unless authorize_admin!
      item = MenuItem.find!(params.int("id"))
      item.label = params.string("label")
      item.item_type = params.string("item_type", "link")
      item.url = params.string("url")
      item.target_type = params.string("target_type")
      item.target_id = params.int?("target_id")

      if item.save
        fragment(MenuView) { |v| v.tree_item(item) }
      else
        render_html("Invalid menu item", 422)
      end
    end

    def destroy
      return unless authorize_admin!
      item = MenuItem.find!(params.int("id"))
      if my_id = item.id
        Calm::Database.connection.exec("UPDATE calm_menu_items SET parent_id = NULL WHERE parent_id = $1", my_id)
      end
      item.destroy
      render_html("")
    end

    def reorder
      return unless authorize_admin!
      body = @context.request.body.try(&.gets_to_end) || "[]"
      nodes = Array(ReorderNode).from_json(body)

      Calm::Database.transaction do
        nodes.each do |node|
          Calm::Database.connection.exec(
            "UPDATE calm_menu_items SET parent_id = $1, position = $2, updated_at = NOW() WHERE id = $3",
            node.parent_id, node.position, node.id
          )
        end
      end

      render_json({status: "ok"})
    end

    def target_options
      return unless authorize_admin!
      item_type = params.string("item_type", "link")
      default_type = Calm::Menu.registered_types.first? || ""
      target_type = params.string("target_type", default_type)
      fragment(MenuView) { |v| MenuView.dynamic_target_fields(v.ui, item_type, target_type, "", nil) }
    end
  end

  class MenuView < Calm::View
    getter ui

    def index(roots : Array(MenuItem))
      sortable_url = "https://" + "cdn.jsdelivr.net" + "/npm/sortablejs@1.15.2/Sortable.min.js"
      script(src: sortable_url) { }

      h1 "Navigation Menu Builder"
      p "Drag items by the ⋮⋮ handle to reorder or nest them under another menu item."

      article do
        h3 "Add Menu Item"
        form_for(MenuItem.new, url: "/admin/menu", htmx_target: "#menu-tree-root", htmx_swap: "beforeend") do |f|
          div(class: "grid") do
            f.text_field :label, placeholder: "Menu Label (e.g. About Us)"

            @ui.select(
              name: "item_type",
              hx_get: "/admin/menu/target_options",
              hx_target: "#new-item-target-fields",
              hx_include: "closest form"
            ) do
              option("Custom Link (URL)", value: "link", selected: "selected")
              unless Calm::Menu.registered_types.empty?
                option("Internal Resource", value: "internal")
              end
            end
          end

          div(id: "new-item-target-fields") do
            MenuView.dynamic_target_fields(@ui, "link", Calm::Menu.registered_types.first? || "", "", nil)
          end

          f.submit "Add to Menu"
        end
      end

      div(id: "menu-tree-root", class: "nested-sortable", style: "margin-top: 1.5rem;") do
        roots.each { |item| tree_item(item) }
      end

      script do
        raw <<-JS
          function initNestedSortables() {
            document.querySelectorAll('.nested-sortable').forEach((el) => {
              if (el.dataset.sortableInit) return;
              el.dataset.sortableInit = "true";
              new Sortable(el, {
                group: 'nested-menu',
                handle: '.drag-handle',
                animation: 150,
                fallbackOnBody: true,
                swapThreshold: 0.65,
                onEnd: saveMenuTree
              });
            });
          }

          function saveMenuTree() {
            const payload = [];
            function walk(container, parentId) {
              const items = Array.from(container.children).filter(el => el.dataset.id);
              items.forEach((el, index) => {
                const id = parseInt(el.dataset.id, 10);
                payload.push({ id: id, parent_id: parentId, position: index });
                const childContainer = el.querySelector(':scope > .nested-sortable');
                if (childContainer) walk(childContainer, id);
              });
            }
            walk(document.getElementById('menu-tree-root'), null);

            fetch('/admin/menu/reorder', {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                'X-CSRF-Token': '#{@ui.csrf_token}'
              },
              body: JSON.stringify(payload)
            });
          }

          document.addEventListener('DOMContentLoaded', initNestedSortables);
          document.body.addEventListener('htmx:afterSwap', initNestedSortables);
          JS
      end
    end

    def tree_item(item : MenuItem)
      div(id: "menu-item-#{item.id}", "data-id": item.id.to_s, style: "margin-bottom: 0.5rem;") do
        article(style: "padding: 0.75rem 1rem; margin-bottom: 0.4rem; display: flex; justify-content: space-between; align-items: center;") do
          div(style: "display: flex; align-items: center; gap: 0.75rem;") do
            span("⋮⋮", class: "drag-handle", style: "cursor: grab; font-weight: bold; opacity: 0.6; user-select: none;")
            strong(item.label)
            small("→ #{item.resolved_url} (#{item.item_type})", style: "opacity: 0.7;")
          end

          div(style: "display: flex; gap: 0.5rem;") do
            button(
              "Edit",
              class: "outline",
              style: "padding: 0.25rem 0.6rem; font-size: 0.8rem; width: auto; margin: 0;",
              hx_get: "/admin/menu/#{item.id}/edit",
              hx_target: "#menu-item-#{item.id}",
              hx_swap: "outerHTML"
            )
            button(
              "Delete",
              class: "secondary outline",
              style: "padding: 0.25rem 0.6rem; font-size: 0.8rem; width: auto; margin: 0;",
              hx_delete: "/admin/menu/#{item.id}",
              hx_target: "#menu-item-#{item.id}",
              hx_swap: "outerHTML",
              hx_confirm: "Delete this menu item?",
              hx_headers: %({"X-CSRF-Token": "#{@ui.csrf_token}"})
            )
          end
        end

        div(class: "nested-sortable", style: "margin-left: 2rem; min-height: 12px; border-left: 2px dashed rgba(128,128,128,0.25); padding-left: 0.75rem;") do
          item.children.each { |child| tree_item(child) }
        end
      end
    end

    def edit_form(item : MenuItem)
      target_box_id = "edit-target-#{item.id}"
      div(id: "menu-item-#{item.id}", "data-id": item.id.to_s, style: "margin-bottom: 0.5rem;") do
        article(style: "padding: 1rem;") do
          form_for(item, url: "/admin/menu/#{item.id}", htmx_target: "#menu-item-#{item.id}") do |f|
            div(class: "grid") do
              f.text_field :label, placeholder: "Label"

              @ui.select(
                name: "item_type",
                hx_get: "/admin/menu/target_options",
                hx_target: "##{target_box_id}",
                hx_include: "closest form"
              ) do
                if item.item_type == "internal"
                  option("Custom Link (URL)", value: "link")
                  option("Internal Resource", value: "internal", selected: "selected")
                else
                  option("Custom Link (URL)", value: "link", selected: "selected")
                  unless Calm::Menu.registered_types.empty?
                    option("Internal Resource", value: "internal")
                  end
                end
              end
            end

            div(id: target_box_id) do
              MenuView.dynamic_target_fields(@ui, item.item_type || "link", item.target_type || Calm::Menu.registered_types.first? || "", item.url || "", item.target_id)
            end

            f.submit "Save"
          end
        end
      end
    end

    def self.dynamic_target_fields(ui : Calm::HtmlBuilder, item_type : String, target_type : String, url : String, selected_id : Int32?)
      if item_type == "internal" && !Calm::Menu.registered_types.empty?
        active_type = Calm::Menu.registered_types.includes?(target_type) ? target_type : Calm::Menu.registered_types.first
        ui.div(class: "grid") do
          ui.select(
            name: "target_type",
            hx_get: "/admin/menu/target_options",
            hx_target: "closest div.grid",
            hx_swap: "outerHTML",
            hx_include: "closest form"
          ) do
            Calm::Menu.registered_types.each do |t_name|
              if t_name == active_type
                ui.option(t_name, value: t_name, selected: "selected")
              else
                ui.option(t_name, value: t_name)
              end
            end
          end

          ui.select(name: "target_id") do
            Calm::Menu.options_for(active_type).each do |opt|
              if opt.id == selected_id
                ui.option(opt.title, value: opt.id.to_s, selected: "selected")
              else
                ui.option(opt.title, value: opt.id.to_s)
              end
            end
          end
        end
      else
        ui.input(type: "text", name: "url", value: url, placeholder: "URL (e.g. /posts or https://example.com)")
      end
    end
  end
end

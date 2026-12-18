require "json"

module Calm
  module Authenticatable
  end

  class Relation(T)
    include Enumerable(T)

    def initialize(@table : String, @columns : Array(String), @allowed : Array(String))
      @wheres = [] of String
      @params = [] of DB::Any
      @order_clause = "ORDER BY id DESC"
      @limit_val : Int32? = nil
      @offset_val : Int32? = nil
    end

    def where(conditions : Hash(Symbol | String, DB::Any)) : self
      conditions.each do |col, val|
        col_name = col.to_s
        raise ArgumentError.new("Invalid column: #{col_name}") unless @allowed.includes?(col_name)
        @params << val
        @wheres << "#{col_name} = $#{@params.size}"
      end
      self
    end

    def order(column : Symbol | String, dir : Symbol = :asc) : self
      col_name = column.to_s
      raise ArgumentError.new("Invalid column: #{col_name}") unless @allowed.includes?(col_name)
      direction = dir.to_s.upcase == "DESC" ? "DESC" : "ASC"
      @order_clause = "ORDER BY #{col_name} #{direction}"
      self
    end

    def limit(count : Int32) : self
      @limit_val = count
      self
    end

    def offset(count : Int32) : self
      @offset_val = count
      self
    end

    def each(&block : T -> Nil)
      sql = String.build do |io|
        io << "SELECT " << @columns.join(", ") << " FROM " << @table
        io << " WHERE " << @wheres.join(" AND ") unless @wheres.empty?
        io << " " << @order_clause
        if l = @limit_val
          @params << l
          io << " LIMIT $" << @params.size
        end
        if o = @offset_val
          @params << o
          io << " OFFSET $" << @params.size
        end
      end

      Calm::Database.connection.query(sql, args: @params) do |rs|
        rs.each { yield T.from_rs(rs) }
      end
    end
  end

  abstract class Model
    include JSON::Serializable
    include Authenticatable

    # --- Kapcsolati makrók ---
    macro belongs_to(name, class_name = nil)
      {%
        target_class = class_name ? class_name.id : name.id.stringify.camelcase.id
        fk = "#{name.id}_id".id
      %}
      def {{ name.id }} : {{ target_class }}?
        if fk_val = @{{ fk }}
          {{ target_class }}.find(fk_val)
        else
          nil
        end
      end
    end

    macro has_many(name, class_name = nil, foreign_key = nil)
      {%
        singular = name.id.stringify.gsub(/s$/, "")
        target_class = class_name ? class_name.id : singular.camelcase.id
        fk = foreign_key ? foreign_key.id.stringify : (@type.name.id.stringify.downcase + "_id")
      %}
      def {{ name.id }} : Array({{ target_class }})
        if my_id = @id
          {{ target_class }}.where({ {{ fk }} => my_id })
        else
          [] of {{ target_class }}
        end
      end
    end

    # --- Fő ORM Mapping makró ---
    macro mapping(fields)
      {% non_id_fields = fields.keys.reject { |k| k.stringify == "id" } %}

      ALLOWED_COLUMNS = ["id", {{ non_id_fields.map(&.stringify).splat }}]

      property id : Int32?

      {% for name, type in fields %}
        {% unless name.stringify == "id" %}
          property {{ name.id }} : {{ type }}?
        {% end %}
      {% end %}

      def initialize(**args)
        {% for name, type in fields %}
          @{{ name.id }} = args[:{{ name.id }}]?
        {% end %}
      end

      {% unless @type.class.has_method?("table_name") %}
        def self.table_name : String
          {{ @type.name.id.stringify.split("::").last.downcase + "s" }}
        end
      {% end %}

      def self.query : Calm::Relation(self)
        Calm::Relation(self).new(self.table_name, ALLOWED_COLUMNS, ALLOWED_COLUMNS)
      end

      def self.from_rs(rs : DB::ResultSet) : self
        obj = new
        obj.id = rs.read(Int32?)
        {% for name, type in fields %}
          {% unless name.stringify == "id" %}
            obj.{{ name.id }} = rs.read({{ type }}?)
          {% end %}
        {% end %}
        obj
      end

      def self.all : Array(self)
        cols = ALLOWED_COLUMNS.join(", ")
        results = [] of self
        Calm::Database.connection.query("SELECT #{cols} FROM #{self.table_name} ORDER BY id DESC") do |rs|
          rs.each { results << from_rs(rs) }
        end
        results
      end

      def self.count : Int64
        Calm::Database.connection.scalar("SELECT COUNT(*) FROM #{self.table_name}").as(Int64)
      end

      def self.paginate(page : Int32 = 1, per_page : Int32 = 10) : Array(self)
        safe_page = page < 1 ? 1 : page
        offset = (safe_page - 1) * per_page
        cols = ALLOWED_COLUMNS.join(", ")
        results = [] of self

        sql = "SELECT #{cols} FROM #{self.table_name} ORDER BY id DESC LIMIT $1 OFFSET $2"
        Calm::Database.connection.query(sql, per_page, offset) do |rs|
          rs.each { results << from_rs(rs) }
        end
        results
      end

      def self.find(id : Int32) : self?
        cols = ALLOWED_COLUMNS.join(", ")
        Calm::Database.connection.query_one?("SELECT #{cols} FROM #{self.table_name} WHERE id = $1", id) do |rs|
          from_rs(rs)
        end
      end

      def self.find!(id : Int32) : self
        find(id) || raise Calm::RecordNotFound.new("#{{{ @type.name.id.stringify }}} not found with id=#{id}")
      end

      def self.where(conditions : Hash(Symbol | String, DB::Any)) : Array(self)
        return all if conditions.empty?

        cols = ALLOWED_COLUMNS.join(", ")
        clauses = [] of String
        values = [] of DB::Any

        conditions.each_with_index do |(col, val), idx|
          col_name = col.to_s
          raise ArgumentError.new("Invalid column name: #{col_name}") unless ALLOWED_COLUMNS.includes?(col_name)
          clauses << "#{col_name} = $#{idx + 1}"
          values << val
        end

        results = [] of self
        sql = "SELECT #{cols} FROM #{self.table_name} WHERE #{clauses.join(" AND ")} ORDER BY id DESC"
        Calm::Database.connection.query(sql, args: values) do |rs|
          rs.each { results << from_rs(rs) }
        end
        results
      end

      def self.search(query : String, in columns : Array(Symbol)) : Array(self)
        clean_query = query.strip
        return all if clean_query.empty?

        cols = ALLOWED_COLUMNS.join(", ")
        escaped_pattern = "%" + clean_query.gsub("\\", "\\\\").gsub("%", "\\%").gsub("_", "\\_") + "%"

        clauses = columns.map do |col|
          col_name = col.to_s
          raise ArgumentError.new("Invalid column name: #{col_name}") unless ALLOWED_COLUMNS.includes?(col_name)
          "#{col_name} ILIKE $1 ESCAPE '\\'"
        end

        results = [] of self
        sql = "SELECT #{cols} FROM #{self.table_name} WHERE #{clauses.join(" OR ")} ORDER BY id DESC"
        Calm::Database.connection.query(sql, escaped_pattern) do |rs|
          rs.each { results << from_rs(rs) }
        end
        results
      end

      def save : Bool
        return false unless valid?

        cols = [{{ non_id_fields.map(&.stringify).splat }}]
        placeholders = cols.map_with_index { |_, i| "$#{i + 1}" }.join(", ")

        if @id.nil?
          sql = "INSERT INTO #{self.class.table_name} (#{cols.join(", ")}) VALUES (#{placeholders}) RETURNING id"
          @id = Calm::Database.connection.scalar(sql, {% for f in non_id_fields %} @{{ f.id }}, {% end %}).as(Int32)
        else
          set_parts = cols.map_with_index { |c, i| "#{c} = $#{i + 1}" }
          set_parts << "updated_at = NOW()"
          sql = "UPDATE #{self.class.table_name} SET #{set_parts.join(", ")} WHERE id = $#{cols.size + 1}"
          Calm::Database.connection.exec(sql, {% for f in non_id_fields %} @{{ f.id }}, {% end %} @id)
        end
        true
      end

      def destroy
        return unless id = @id
        Calm::Database.connection.exec("DELETE FROM #{self.class.table_name} WHERE id = $1", id)
      end
    end

    def valid? : Bool
      true
    end

    macro validates_presence_of(fields)
      def valid? : Bool
        {% for field in fields %}
          val = @{{ field.id }}
          return false if val.nil? || (val.is_a?(String) && val.blank?)
        {% end %}
        true
      end
    end
  end
end

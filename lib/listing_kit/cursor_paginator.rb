# frozen_string_literal: true

module ListingKit
  # Keyset pagination over column and expression sorts, NULL-aware, with the
  # primary key as tie-breaker.
  class CursorPaginator
    def initialize(relation:, terms:, page_size:, cursor:, total:, prev:)
      @page_size = page_size
      @total = total
      @prev = prev
      @terms = keyset_terms(relation, terms)
      joins = @terms.filter_map(&:joins).uniq
      @relation = joins.any? ? relation.joins(*joins) : relation
      @secret = ListingKit.config.pagination.cursor.secret
      @encrypt = ListingKit.config.pagination.cursor.encrypt
      @digest = ListingKit.config.pagination.cursor.digest
      @row_comparison = ListingKit.config.pagination.cursor.row_comparison
      @cursor = decode(cursor)
    end

    # => [Array of records, ListingKit::Page]
    def call
      records, more = fetch(backward? ? invert(@terms) : @terms, reverse: backward?)

      # Rows deleted around the cursor: rather than a short or empty page the
      # client cannot leave, serve the first page (going back) or the last page
      # (going forward past the end).
      if backward? && !more && records.size < @page_size
        @cursor = nil
        records, more = fetch(@terms)
      elsif !backward? && @cursor && records.empty?
        return last_page
      end

      [records, build_page(records, more)]
    end

    def apply
      scoped(@terms).limit(@page_size)
    end

    private

    # One page in `terms` order (page_size + 1 rows tell whether more follow).
    def fetch(terms, reverse: false)
      rows = scoped(terms).limit(@page_size + 1).to_a
      more = rows.size > @page_size
      records = rows.first(@page_size)
      records.reverse! if reverse
      [records, more]
    end

    def last_page
      @cursor = nil
      records, more = fetch(invert(@terms), reverse: true)
      [records, page(next_cursor: nil, prev_cursor: more ? token(:prev, records.first) : nil)]
    end

    def backward? = @cursor&.direction == :prev

    # Column and expression terms, ending with the primary key.
    def keyset_terms(relation, terms)
      not_cursorable = terms.find { |term| term.kind == :lambda }
      raise SortNotCursorableError, not_cursorable.name if not_cursorable

      # A repeated name keeps its first direction: ORDER BY and WHERE must agree.
      terms = terms.uniq(&:name)
      primary_key = Array(relation.klass.primary_key).map(&:to_s)
      raise ArgumentError, "cursor pagination requires a primary key on #{relation.klass.name}" if primary_key.empty?

      tie_direction = terms.last&.direction || :asc
      missing = primary_key.reject { |key| terms.any? { |term| term.kind == :column && term.name == key } }
      terms + missing.map { |key| SortTerm.column(relation, key, tie_direction) }
    end

    def fingerprint = @terms.map { |t| "#{t.name}:#{t.direction}:#{t.nulls}" }.join(",")

    # Where NULLs sit for a term: the declared placement, else the database's
    # default for a nullable column or any expression (PostgreSQL treats NULL as
    # the largest value, MySQL and SQLite as the smallest), else none.
    def nulls_position(term)
      return term.nulls if term.nulls
      # :nocov:
      return nil if term.kind == :column && @relation.klass.columns_hash[term.name]&.null == false
      # :nocov:

      nulls_largest = @relation.klass.connection.adapter_name.match?(/postg/i)
      (term.direction == :asc) == nulls_largest ? :last : :first
    end

    # Reading a page backwards: every direction and NULL placement flips.
    def invert(terms)
      terms.map do |term|
        term.with(direction: term.direction == :asc ? :desc : :asc,
                  nulls: { first: :last, last: :first }[term.nulls])
      end
    end

    def decode(token)
      return nil if token.nil? || token == ""
      raise InvalidCursorError unless token.is_a?(String)

      cursor = Cursor.decode(token, secret: @secret, encrypt: @encrypt, digest: @digest)
      raise InvalidCursorError unless cursor.fingerprint == fingerprint && cursor.values.size == @terms.size

      kinds = cursor.kinds || []
      cursor.with(values: @terms.each_with_index.map { |term, i| cast_value(term, cursor.values[i], kinds[i]) })
    end

    # Only JSON scalars a token we produced can hold; anything else is a forged token.
    # null is only valid for a term that can be NULL (nulls: declared, a
    # nullable column or an expression).
    def cast_value(term, raw, kind)
      return nil if raw.nil? && nulls_position(term)
      raise InvalidCursorError unless [String, Integer, Float, true, false].any? { |type| type === raw }
      raise InvalidCursorError if raw.is_a?(Float) && !raw.finite?
      raise InvalidCursorError if raw.is_a?(String) && (!raw.valid_encoding? || raw.include?("\0"))

      type = kind && untyped?(term) ? ActiveRecord::Type.lookup(kind.to_sym, adapter: adapter) : term.type
      value = type.cast(raw)
      raise InvalidCursorError if value.nil? || (value.respond_to?(:finite?) && !value.finite?)

      type.serialize(value)
      value
    rescue ArgumentError, TypeError, ActiveModel::RangeError
      raise InvalidCursorError
    end

    def scoped(terms)
      relation = @relation.reorder(*terms.flat_map { |term| SortSql.order_nodes(term) })
      relation = SortSql.with_distinct_order_columns(relation, terms) if @relation.distinct_value
      @cursor ? relation.where(after(terms, @cursor.values)) : relation
    end

    # (t1 after v1) OR (t1 = v1 AND t2 after v2) OR ... — or, when every term
    # goes the same way and none can be NULL, the equivalent row comparison
    # (t1, t2) > (v1, v2), which an index on (t1, t2) serves directly.
    def after(terms, values)
      return row_comparison(terms, values) if row_comparable?(terms, values)

      terms.each_index.filter_map { |i|
        beyond = beyond(terms[i], values[i])
        next unless beyond

        equal = (0...i).map { |j| equal(terms[j], values[j]) }
        Arel::Nodes::Grouping.new((equal + [beyond]).reduce { |a, b| a.and(b) })
      }.reduce { |a, b| a.or(b) } || Arel.sql("1 = 0")
    end

    # Applicable when every term goes the same way and none can be NULL.
    # :auto leaves MySQL out: it does not turn row comparisons into index range
    # scans (it scans and filters), while it does range-scan the OR form.
    def row_comparable?(terms, values)
      enabled =
        case @row_comparison
        when :auto then !@relation.klass.connection.adapter_name.match?(/mysql|trilogy/i)
        else @row_comparison
        end
      enabled && terms.map(&:direction).uniq.size == 1 && values.none?(&:nil?) &&
        terms.none? { |term| nulls_position(term) }
    end

    def row_comparison(terms, values)
      connection = @relation.klass.connection
      left = terms.map(&:sql) # column terms only: expressions are nullable, so never row-compared
      right = terms.zip(values).map { |term, value| connection.quote(database_value(term, value)) }
      operator = terms.first.direction == :asc ? ">" : "<"
      Arel.sql("(#{left.join(", ")}) #{operator} (#{right.join(", ")})")
    end

    def equal(term, value)
      expr = SortSql.expression(term)
      value.nil? ? expr.eq(nil) : expr.eq(quoted(term, value))
    end

    # Rows strictly after `value` for this term, or nil when there are none.
    def beyond(term, value)
      expr = SortSql.expression(term)
      nulls = nulls_position(term)
      if value.nil?
        nulls == :first ? expr.not_eq(nil) : nil
      else
        compared = term.direction == :asc ? expr.gt(quoted(term, value)) : expr.lt(quoted(term, value))
        nulls == :last ? Arel::Nodes::Grouping.new(compared.or(expr.eq(nil))) : compared
      end
    end

    # Times and dates are quoted by the connection (its own format and time zone),
    # so they compare correctly even when the expression is untyped.
    def quoted(term, value) = Arel::Nodes.build_quoted(database_value(term, value))

    def database_value(term, value)
      value.is_a?(Time) || value.is_a?(Date) ? value : term.type.serialize(value)
    end

    def untyped?(term) = term.type.instance_of?(ActiveModel::Type::Value)

    def adapter = ActiveRecord::Type.adapter_name_from(@relation.klass)

    def kind_of_value(value)
      case value
      when Time, DateTime, ActiveSupport::TimeWithZone then "datetime"
      when Date then "date"
      when BigDecimal then "decimal"
      end
    end

    def build_page(records, more)
      next_cursor, prev_cursor =
        if backward?
          # A backward page here is never empty: an empty one falls back to the first page.
          [token(:next, records.last), more ? token(:prev, records.first) : nil]
        else
          [more ? token(:next, records.last) : nil, @cursor && records.any? ? token(:prev, records.first) : nil]
        end

      page(next_cursor: next_cursor, prev_cursor: prev_cursor)
    end

    def page(next_cursor:, prev_cursor:)
      Page.new(mode: :cursor, page_size: @page_size, next_cursor: next_cursor,
               prev_cursor: @prev ? prev_cursor : nil,
               total_count: @total ? @relation.unscope(:order).count(:all) : nil,
               total_enabled: @total, prev_enabled: @prev)
    end

    def token(direction, record)
      values = sort_values(record)
      kinds = @terms.zip(values).map { |term, value| kind_of_value(value) if untyped?(term) }
      Cursor.encode(direction: direction, values: values.map { serialize(_1) }, fingerprint: fingerprint,
                    kinds: kinds.any? ? kinds : nil, secret: @secret, encrypt: @encrypt, digest: @digest)
    end

    # The record's value for every term. Columns are read from the record when
    # selected; expressions (and columns left out of a custom select) are read
    # with a lookup by primary key, so no internal column is added to the
    # records the application serializes.
    def sort_values(record)
      keys = Array(@relation.klass.primary_key).map(&:to_s)
      # Rails exposes an unselected primary key as nil; a real one is never NULL.
      if keys.any? { |key| record.read_attribute(key).nil? }
        raise ArgumentError, "cursor pagination needs the primary key in the selected columns"
      end

      missing = @terms.reject { |term| term.kind == :column && record.has_attribute?(term.name) }
      looked_up = missing.any? ? lookup(record, keys, missing) : {}
      @terms.map do |term|
        raw = looked_up.fetch(term) { record.read_attribute(term.name) }
        raw.nil? ? nil : term.type.cast(raw)
      end
    end

    def lookup(record, keys, terms)
      scope = @relation.unscope(:select, :order, :limit, :offset).where(keys.to_h { |key| [key, record.read_attribute(key)] })
      row = scope.pick(*terms.map { |term| SortSql.expression(term) })
      terms.zip(terms.size == 1 ? [row] : Array(row)).to_h
    end

    # Times keep microseconds: the default JSON encoding truncates to milliseconds.
    def serialize(value)
      case value
      when Time, DateTime, ActiveSupport::TimeWithZone then value.iso8601(6)
      when Date then value.iso8601
      when BigDecimal then value.to_s
      else value
      end
    end
  end
end

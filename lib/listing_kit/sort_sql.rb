# frozen_string_literal: true

module ListingKit
  # SQL nodes for column and expression sort terms.
  module SortSql
    module_function

    # Expressions are parenthesized so operators inside them keep their meaning
    # once compared (`(price > 2) > TRUE`).
    def expression(term)
      sql = Arel.sql(term.sql)
      term.kind == :expression ? Arel::Nodes::Grouping.new(sql) : sql
    end

    # NULL placement (portable CASE, independent of the direction) then the expression.
    def order_nodes(term, direction = term.direction, nulls = term.nulls)
      expr = expression(term)
      nodes = []
      nodes << Arel.sql(nulls_sql(term, nulls)).asc if nulls
      nodes << (direction == :desc ? expr.desc : expr.asc)
    end

    def nulls_sql(term, nulls)
      first, last = nulls == :first ? [0, 1] : [1, 0]
      "CASE WHEN (#{term.sql}) IS NULL THEN #{first} ELSE #{last} END"
    end

    # SELECT DISTINCT needs every ORDER BY expression in the select list
    # (required by PostgreSQL, done on every database for identical results):
    # adds the expressions and CASE nodes under aliases.
    def with_distinct_order_columns(relation, terms)
      return relation unless relation.distinct_value

      extra = terms.each_with_index.flat_map do |term, i|
        next [] if term.kind == :lambda

        nodes = []
        nodes << "#{nulls_sql(term, term.nulls)} AS listing_kit_nulls_#{i}" if term.nulls
        nodes << "#{expression(term).to_sql} AS listing_kit_order_#{i}" if term.kind == :expression
        nodes
      end
      with_select(relation, extra.map { Arel.sql(_1) })
    end

    # Adds columns to the select list, keeping an existing select or `table.*`.
    def with_select(relation, nodes)
      return relation if nodes.empty?

      base = relation.select_values.any? ? [] : [relation.klass.arel_table[Arel.star]]
      relation.select(*base, *nodes)
    end
  end
end

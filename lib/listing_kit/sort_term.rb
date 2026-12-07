# frozen_string_literal: true

module ListingKit
  # One resolved sort criterion.
  # kind: :column, :expression (declared with sql:) or :lambda (declared with a lambda).
  # callable: the lambda for :lambda terms.
  # sql: the SQL expression to order and compare on (nil for a scope).
  # type: ActiveModel type used to read and cast cursor values.
  # nulls: nil, :first or :last.
  SortTerm = Data.define(:name, :direction, :kind, :sql, :joins, :type, :nulls, :callable) do
    def initialize(name:, direction:, kind:, sql: nil, joins: nil, type: nil, nulls: nil, callable: nil)
      super
    end

    def self.column(relation, name, direction, nulls: nil)
      klass = relation.klass
      sql = "#{klass.connection.quote_table_name(klass.table_name)}.#{klass.connection.quote_column_name(name)}"
      new(name: name, direction: direction, kind: :column, sql: sql,
          type: klass.type_for_attribute(name), nulls: nulls)
    end
  end
end

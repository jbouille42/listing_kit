# frozen_string_literal: true

module ListingKit
  # Argument checks for sort definitions (listing_sort, sortable options).
  # partial: true (controller) allows adjustments without sql:, merged onto the
  # model's definition.
  module SortDeclaration
    module_function

    def definition!(names, sql:, joins:, type:, nulls:, callable: nil, partial: false)
      return if [callable, sql, joins, type, nulls].all?(&:nil?)
      raise ArgumentError, "a sort definition needs exactly one name" unless names.size == 1

      Definitions.callable!(callable)
      Definitions.sql!(sql)
      Definitions.type!(type)
      unless nulls.nil? || %i[first last].include?(nulls)
        raise ArgumentError, "nulls: must be :first or :last, got #{nulls.inspect}"
      end
      if callable
        raise ArgumentError, "a lambda sort takes no sql:, joins:, type: or nulls:" if [sql, joins, type, nulls].any?

        return { callable: callable }.freeze
      end
      raise ArgumentError, "joins: and type: need sql:" if !partial && sql.nil? && (joins || type)

      { sql: sql, joins: joins, type: type, nulls: nulls }.compact.freeze
    end

    def default_sort!(default, declared)
      sort = Validation.sort_hash!(default)
      undeclared = sort.keys.map(&:to_s) - declared
      raise ArgumentError, "default sort uses undeclared sorts: #{undeclared.join(", ")}" if undeclared.any?

      sort.freeze
    end
  end
end

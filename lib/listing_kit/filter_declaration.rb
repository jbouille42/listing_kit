# frozen_string_literal: true

module ListingKit
  # Argument checks for filter definitions (listing_filter, filterable options).
  # partial: true (controller) allows adjustments without sql:, merged onto the
  # model's definition.
  module FilterDeclaration
    module_function

    def definition!(names, callable: nil, sql: nil, joins: nil, type: nil, partial: false)
      return if [callable, sql, joins, type].all?(&:nil?)
      raise ArgumentError, "a filter definition needs exactly one name" unless names.size == 1

      Definitions.callable!(callable)
      Definitions.sql!(sql)
      Definitions.type!(type)
      raise ArgumentError, "give either a lambda or sql:, not both" if callable && sql
      raise ArgumentError, "a lambda filter takes no joins: or type:" if callable && (joins || type)
      raise ArgumentError, "joins: and type: need sql:" if !partial && sql.nil? && callable.nil?

      { callable: callable, sql: sql, joins: joins, type: type }.compact.freeze
    end
  end
end

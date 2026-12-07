# frozen_string_literal: true

module ListingKit
  # Filter and sort definitions that belong to the model. Controllers expose
  # them by name with `filterable` / `sortable`.
  #
  #   class Product < ApplicationRecord
  #     extend ListingKit::Model
  #     listing_filter :search, ->(value) { where("title ILIKE ?", "%#{value}%") }
  #     listing_filter :category, sql: "categories.label", joins: :category
  #     listing_sort :category, sql: "categories.label", joins: :category
  #     listing_sort :popularity, ->(direction) { order(views_count: direction) }
  #     listing_sort :recent, :by_publication   # name of a scope taking the direction
  #   end
  module Model
    def self.extended(base)
      %i[listing_filter_definitions listing_sort_definitions].each do |name|
        next if base.respond_to?(name)

        base.class_attribute name, instance_accessor: false, instance_predicate: false, default: {}.freeze
      end
    end

    # A lambda evaluated on the relation with the filter value (or the name of a
    # scope taking it), or an SQL
    # expression compared to the value (`=`, or `IN` for an array), the value
    # being cast with type: (a string without it).
    def listing_filter(name, callable = nil, sql: nil, joins: nil, type: nil)
      Definitions.names!([name])
      definition = FilterDeclaration.definition!([name], callable: callable, sql: sql, joins: joins, type: type)
      raise ArgumentError, "listing_filter :#{name} needs a lambda or sql:" unless definition

      self.listing_filter_definitions = listing_filter_definitions.merge(name.to_s => definition).freeze
    end

    # A lambda evaluated on the relation with "asc" / "desc", or the name of a
    # scope taking it (offset mode only), or nulls: alone for a plain column,
    # or an SQL expression with optional joins:, type: and nulls:.
    def listing_sort(name, callable = nil, sql: nil, joins: nil, type: nil, nulls: nil)
      Definitions.names!([name])
      definition = SortDeclaration.definition!([name], callable: callable, sql: sql, joins: joins, type: type,
                                                       nulls: nulls)
      raise ArgumentError, "listing_sort :#{name} needs a lambda, a scope name, sql: or nulls:" unless definition

      self.listing_sort_definitions = listing_sort_definitions.merge(name.to_s => definition).freeze
    end
  end
end

# frozen_string_literal: true

module ListingKit
  module Sorting
    extend ActiveSupport::Concern

    UNSET = Object.new.freeze
    private_constant :UNSET

    included do
      class_attribute :listing_sorts, instance_accessor: false, instance_predicate: false, default: [].freeze
      # nil follows ListingKit.config.sorting.default, false disables, Hash applies.
      class_attribute :listing_default_sort, instance_accessor: false, instance_predicate: false, default: nil
      # name => { sql:, joins:, type:, nulls: } for sorts declared with options.
      class_attribute :listing_sort_definitions, instance_accessor: false, instance_predicate: false,
                                                 default: {}.freeze
      # :raise or :ignore for undeclared sorts; nil follows config.sorting.undeclared.
      class_attribute :listing_sorts_undeclared, instance_accessor: false, instance_predicate: false, default: nil
    end

    class_methods do
      def sortable(*names, default: UNSET, undeclared: nil, sql: nil, joins: nil, type: nil, nulls: nil)
        Definitions.names!(names)
        definition = SortDeclaration.definition!(names, sql: sql, joins: joins, type: type, nulls: nulls, partial: true)
        self.listing_sorts_undeclared = Validation.undeclared_mode!(undeclared) unless undeclared.nil?
        self.listing_sorts = (listing_sorts + names.map(&:to_s)).uniq.freeze
        if definition
          self.listing_sort_definitions = listing_sort_definitions.merge(names.first.to_s => definition).freeze
        end
        return if default.equal?(UNSET)

        self.listing_default_sort =
          case default
          when false, nil then default # false: no default sort; nil: follow config.sorting.default
          else SortDeclaration.default_sort!(default, listing_sorts)
          end
      end
    end

    protected

    def sort_terms(relation)
      Sorter.new(self.class, params).terms(relation)
    end

    def apply_sorting(relation)
      Sorter.new(self.class, params).apply(relation)
    end
  end
end

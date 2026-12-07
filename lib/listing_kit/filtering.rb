# frozen_string_literal: true

module ListingKit
  module Filtering
    extend ActiveSupport::Concern

    included do
      class_attribute :listing_filters, instance_accessor: false, instance_predicate: false, default: [].freeze
      # :raise or :ignore for undeclared filters; nil follows config.filtering.undeclared.
      class_attribute :listing_filters_undeclared, instance_accessor: false, instance_predicate: false, default: nil
      # name => { sql:, joins:, type: } overriding the model's listing_filter for this controller.
      class_attribute :listing_filter_definitions, instance_accessor: false, instance_predicate: false,
                                                   default: {}.freeze
    end

    class_methods do
      def filterable(*names, undeclared: nil, sql: nil, joins: nil, type: nil)
        Definitions.names!(names)
        definition = FilterDeclaration.definition!(names, sql: sql, joins: joins, type: type, partial: true)
        self.listing_filters = (listing_filters + names.map(&:to_s)).uniq.freeze
        self.listing_filters_undeclared = Validation.undeclared_mode!(undeclared) unless undeclared.nil?
        return unless definition

        self.listing_filter_definitions = listing_filter_definitions.merge(names.first.to_s => definition).freeze
      end
    end

    protected

    def apply_filters(relation)
      Filterer.new(self.class, params).apply(relation)
    end
  end
end

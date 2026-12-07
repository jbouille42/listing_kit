# frozen_string_literal: true

module ListingKit
  # Helpers shared by filter and sort definitions.
  module Definitions
    module_function

    # A controller definition with sql: replaces the model's; one with only
    # adjustments (joins:, type:, nulls:) is merged onto it. Adjustments that
    # would be ignored (joins:/type: without sql:, anything on a lambda or
    # scope name) raise instead.
    def merge(model_definition, controller_definition, name)
      return model_definition || {} unless controller_definition
      return controller_definition if controller_definition[:sql]

      merged = (model_definition || {}).merge(controller_definition)
      if merged[:callable]
        raise ArgumentError, "`#{name}` is a lambda or scope definition: joins:, type: and nulls: do not apply"
      end
      if !merged[:sql] && (merged[:joins] || merged[:type])
        raise ArgumentError, "`#{name}`: joins: and type: need sql: (in the controller or the model)"
      end

      merged
    end

    # Names given to filterable / sortable: Symbols or Strings only.
    def names!(names)
      invalid = names.reject { |name| name.is_a?(Symbol) || name.is_a?(String) }
      return if invalid.empty?

      raise ArgumentError, "names must be Symbols or Strings (lambdas belong to listing_filter / listing_sort " \
                           "on the model), got #{invalid.map(&:inspect).join(", ")}"
    end

    # A type name is looked up in ActiveRecord's registry for the model's
    # adapter (so :datetime follows ActiveRecord.default_timezone and :uuid works
    # on PostgreSQL); a type object is used as is.
    def resolve_type(model, type, default)
      case type
      when nil then default
      when Symbol then ActiveRecord::Type.lookup(type, adapter: ActiveRecord::Type.adapter_name_from(model))
      else type
      end
    end

    def type!(type)
      return if type.nil? || type.is_a?(Symbol) || (type.respond_to?(:cast) && type.respond_to?(:serialize))

      raise ArgumentError, "type: must be a type name (Symbol) or a type object, got #{type.inspect}"
    end

    # A Symbol (scope name) or a Proc. A lambda must accept the one argument it
    # is given (the filter value or the sort direction).
    def callable!(callable)
      return if callable.nil? || callable.is_a?(Symbol)
      raise ArgumentError, "expected a lambda or a scope name (Symbol), got #{callable.inspect}" unless callable.is_a?(Proc)
      return unless callable.lambda?

      arity = callable.arity
      return if arity == 1 || (arity.negative? && arity.abs <= 2)

      raise ArgumentError, "the lambda must take one argument (the value or the direction), it takes #{arity}"
    end

    def sql!(sql)
      return if sql.nil? || (sql.is_a?(String) && sql.present?)

      raise ArgumentError, "sql: must be a non-empty String"
    end
  end
end

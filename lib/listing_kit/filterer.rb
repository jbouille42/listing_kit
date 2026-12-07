# frozen_string_literal: true

module ListingKit
  # Applies params[filters] to a relation according to the controller's declarations.
  class Filterer
    # Strong params' scalars minus uploaded files, which cannot be used in a WHERE.
    SCALAR_TYPES = ActionController::Parameters::PERMITTED_SCALAR_TYPES.reject do |type|
      type.name.to_s.end_with?("UploadedFile")
    end.freeze

    def initialize(controller_class, params)
      @declared = controller_class.listing_filters
      @definitions = controller_class.listing_filter_definitions
      config = ListingKit.config.filtering
      @ignore_undeclared = (controller_class.listing_filters_undeclared || config.undeclared) == :ignore
      @raw = params[config.param]
    end

    def apply(relation)
      return relation unless @raw.is_a?(ActionController::Parameters)

      @raw.keys.each do |name|
        unless @declared.include?(name)
          next if @ignore_undeclared

          raise FilterNotAllowedError, name
        end

        relation = apply_filter(relation, name, value!(name))
      end
      relation
    end

    private

    # A scalar or an array of scalars; nested hashes are never accepted. Checked
    # by hand rather than with #permit so action_on_unpermitted_parameters
    # never fires.
    def value!(name)
      value = @raw[name]
      valid = value.is_a?(Array) ? value.all? { |v| scalar?(v) } : scalar?(value)
      raise FilterNotAllowedError, name unless valid

      value
    end

    def scalar?(value)
      SCALAR_TYPES.any? { |type| value.is_a?(type) }
    end

    # Controller definition, else model definition (ListingKit::Model), else column.
    def apply_filter(relation, name, value)
      definition = Definitions.merge(model_definitions(relation)[name], @definitions[name], name)
      if definition[:callable]
        ListingKit.call_definition(relation, definition[:callable], value)
      elsif definition[:sql]
        relation = relation.joins(definition[:joins]) if definition[:joins]
        sql_filter(relation, name, definition, value)
      elsif relation.klass.column_names.include?(name)
        relation.where(name => value)
      else
        raise FilterNotExistsError, name
      end
    end

    def sql_filter(relation, name, definition, value)
      type = Definitions.resolve_type(relation.klass, definition[:type], ActiveModel::Type::String.new)
      expression = Arel::Nodes::Grouping.new(Arel.sql(definition[:sql]))
      if value.is_a?(Array)
        relation.where(in_condition(expression, value.map { |v| FilterValue.cast!(name, type, v) }))
      else
        relation.where(expression.eq(FilterValue.cast!(name, type, value)))
      end
    end

    # Like a column filter: nil in the list also matches NULL rows.
    def in_condition(expression, values)
      nils, present = values.partition(&:nil?)
      return expression.in([]) if values.empty?

      conditions = []
      conditions << expression.in(present.map { |v| Arel::Nodes.build_quoted(v) }) unless present.empty?
      conditions << expression.eq(nil) unless nils.empty?
      Arel::Nodes::Grouping.new(conditions.reduce { |a, b| a.or(b) })
    end

    def model_definitions(relation)
      model = relation.klass
      model.respond_to?(:listing_filter_definitions) ? model.listing_filter_definitions : {}
    end
  end
end

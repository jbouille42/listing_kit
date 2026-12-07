# frozen_string_literal: true

module ListingKit
  # Resolves params[sorting] (or the default sort) into SortTerms and applies them.
  class Sorter
    def initialize(controller_class, params)
      @declared = controller_class.listing_sorts
      @default_sort = controller_class.listing_default_sort
      @definitions = controller_class.listing_sort_definitions
      config = ListingKit.config.sorting
      @ignore_undeclared = (controller_class.listing_sorts_undeclared || config.undeclared) == :ignore
      @raw = params[config.param]
    end

    def terms(relation)
      requested = requested_sorts.filter_map do |name, direction|
        next resolve(relation, name, direction) if @declared.include?(name)
        next if @ignore_undeclared

        raise SortNotAllowedError, name
      end
      # A repeated name keeps its first direction.
      terms = (requested.any? ? requested : default_terms(relation)).uniq(&:name)
      with_primary_key_tie_breaker(relation, terms)
    end

    # The listing's sort replaces any order already on the relation (e.g. from an
    # authorization scope); with no sort at all (default: false) it is kept.
    def apply(relation)
      terms = terms(relation)
      relation = relation.unscope(:order) if terms.any?
      joins = terms.filter_map(&:joins).uniq
      relation = relation.joins(*joins) if joins.any?
      relation = SortSql.with_distinct_order_columns(relation, terms)
      terms.reduce(relation) do |rel, term|
        if term.kind == :lambda
          ListingKit.call_definition(rel, term.callable, term.direction.to_s)
        else
          rel.order(*SortSql.order_nodes(term))
        end
      end
    end

    private

    # [[name, direction], ...] from an array or an indexed hash; malformed entries are skipped.
    def requested_sorts
      entries =
        case @raw
        when Array then @raw
        when ActionController::Parameters then @raw.keys.sort_by { |key| index_order(key) }.map { @raw[_1] }
        else []
        end

      entries.filter_map do |entry|
        next unless entry.is_a?(ActionController::Parameters) && entry[:name].present?

        direction = entry[:direction].to_s.strip.downcase == "desc" ? :desc : :asc
        [entry[:name].to_s, direction]
      end
    end

    # Decimal indexes in numeric order ("9" before "010"), then other keys by name.
    def index_order(key)
      index = Integer(key, 10, exception: false)
      index ? [0, index, key] : [1, 0, key]
    end

    # Controller default, else global default, else primary key ascending.
    def default_terms(relation)
      sort = @default_sort.nil? ? ListingKit.config.sorting.default : @default_sort
      return [] if sort == false
      return primary_key_terms(relation, :asc) if sort.nil?

      sort.map { |name, direction| resolve(relation, name.to_s, direction) }
    end

    # Rows tied on every sort column keep a stable order across pages.
    def with_primary_key_tie_breaker(relation, terms)
      return terms if terms.empty?

      columns = terms.select { |term| term.kind == :column }.map(&:name)
      terms + primary_key_terms(relation, terms.last.direction).reject { |term| columns.include?(term.name) }
    end

    def primary_key_terms(relation, direction)
      Array(relation.klass.primary_key).map { |key| SortTerm.column(relation, key.to_s, direction) }
    end

    # Definition from the controller, else from the model (ListingKit::Model);
    # then: lambda, else expression, else column.
    def resolve(relation, name, direction)
      definition = Definitions.merge(model_definitions(relation)[name], @definitions[name], name)
      if definition[:callable]
        SortTerm.new(name: name, direction: direction, kind: :lambda, callable: definition[:callable])
      elsif definition[:sql]
        SortTerm.new(name: name, direction: direction, kind: :expression, sql: definition[:sql],
                     joins: definition[:joins],
                     type: Definitions.resolve_type(relation.klass, definition[:type], ActiveModel::Type::Value.new),
                     nulls: definition[:nulls])
      elsif relation.klass.column_names.include?(name)
        SortTerm.column(relation, name, direction, nulls: definition[:nulls])
      else
        raise SortNotExistsError, name
      end
    end

    def model_definitions(relation)
      model = relation.klass
      model.respond_to?(:listing_sort_definitions) ? model.listing_sort_definitions : {}
    end

  end
end

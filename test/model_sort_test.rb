# frozen_string_literal: true

require "test_helper"

class ModelSortedProduct < ActiveRecord::Base
  self.table_name = "products"
  extend ListingKit::Model

  belongs_to :category, class_name: "ProductCategory", optional: true

  listing_sort :category, sql: "product_categories.label", joins: :category
  listing_sort :title_ci, sql: "LOWER(products.title)"
  listing_sort :published_at, nulls: :last

  listing_filter :category, sql: "product_categories.label", joins: :category
  listing_filter :title_prefix, ->(value) { where("products.title LIKE ?", "#{value}%") }

  listing_filter :price_sql, sql: "products.price", type: :decimal
  listing_filter :published_on, sql: "products.released_on", type: :date
  listing_filter :title_sql, sql: "products.title"

  scope :published_since, ->(date) { where("products.published_at >= ?", date) }
  scope :by_title_length, ->(direction) { order(Arel.sql("LENGTH(products.title) #{direction == "desc" ? "DESC" : "ASC"}")) }
  listing_filter :since, :published_since
  listing_sort :title_length, :by_title_length
end

class SpecialModelSortedProduct < ModelSortedProduct
  listing_sort :title_ci, sql: "products.title"
end

# Sort definitions declared on the model; controllers expose them by name and
# may override one for a specific case.
class ModelSortTest < Minitest::Test
  class ProductsController < ActionController::API
    include ListingKit::Controller
    sortable :category, :title_ci, :published_at
    paginate page_size: 2
  end

  CURSOR = Class.new(ProductsController) { paginate mode: :cursor }

  def setup
    super
    ModelSortedProduct.delete_all
    ProductCategory.delete_all
    alpha = ProductCategory.create!(label: "alpha")
    zeta = ProductCategory.create!(label: "zeta")
    [["banana", zeta, nil], ["Apple", alpha, Time.utc(2026, 1, 2)], ["cherry", zeta, Time.utc(2026, 1, 1)],
     ["apple", alpha, nil]].each do |title, category, published_at|
      ModelSortedProduct.create!(title: title, category: category, published_at: published_at)
    end
  end

  def all_ids(klass, sorting, model = ModelSortedProduct)
    ids = []
    cursor = nil
    loop do
      result = build_controller(klass, { sorting: sorting, cursor: cursor }.compact).send(:listing_for, model.all)
      ids.concat(result.records.map(&:id))
      cursor = result.next_cursor
      return ids if klass.listing_pagination_mode != :cursor || cursor.nil?
    end
  end

  def by(&key) = ModelSortedProduct.all.sort_by { [key.call(_1), _1.id] }.map(&:id)

  # Plain string order follows the database collation, not Ruby's byte order.
  def by_title = ModelSortedProduct.order(:title, :id).ids

  def test_controller_uses_model_definitions_in_both_modes
    expected = by { _1.category.label }
    assert_equal expected.first(2), all_ids(ProductsController, [{ name: "category" }])
    assert_equal expected, all_ids(CURSOR, [{ name: "category" }])
    assert_equal by { _1.title.downcase }, all_ids(CURSOR, [{ name: "title_ci" }])
  end

  def test_model_nulls_placement
    with_value = ModelSortedProduct.where.not(published_at: nil).order(:published_at, :id).ids
    without = ModelSortedProduct.where(published_at: nil).order(:id).ids
    assert_equal with_value + without, all_ids(CURSOR, [{ name: "published_at" }])
  end

  def test_controller_definition_overrides_model
    override = Class.new(CURSOR) { sortable :title_ci, sql: "products.title" }
    assert_equal by_title, all_ids(override, [{ name: "title_ci" }])
    assert_equal by { _1.title.downcase }, all_ids(CURSOR, [{ name: "title_ci" }])
  end

  def test_partial_controller_override_keeps_model_sql
    tweak = Class.new(CURSOR) { sortable :title_ci, nulls: :first }
    term = build_controller(tweak, sorting: [{ name: "title_ci" }]).send(:sort_terms, ModelSortedProduct.all).first
    assert_equal [:expression, "LOWER(products.title)", :first], [term.kind, term.sql, term.nulls]
    assert_equal by { _1.title.downcase }, all_ids(tweak, [{ name: "title_ci" }])
  end

  def test_type_and_joins_adjustments_merge_onto_model_sql
    typed = Class.new(CURSOR) { sortable :title_ci, type: :string }
    term = build_controller(typed, sorting: [{ name: "title_ci" }]).send(:sort_terms, ModelSortedProduct.all).first
    assert_equal [:expression, "LOWER(products.title)"], [term.kind, term.sql]
    assert_kind_of ActiveModel::Type::String, term.type

    filter = Class.new(FilteredController) { filterable :category, joins: :category }
    assert_equal %w[banana cherry], filtered(filter, category: "zeta")
  end

  def test_model_subclass_inherits_and_overrides
    assert_equal by_title, all_ids(CURSOR, [{ name: "title_ci" }], SpecialModelSortedProduct)
    assert_equal by { _1.category.label }, all_ids(CURSOR, [{ name: "category" }], SpecialModelSortedProduct)
    assert_equal "LOWER(products.title)", ModelSortedProduct.listing_sort_definitions["title_ci"][:sql]
  end

  class FilteredController < ActionController::API
    include ListingKit::Filtering
    filterable :category, :title_prefix
  end

  def filtered(klass, filters, model = ModelSortedProduct)
    build_controller(klass, filters: filters).send(:apply_filters, model.all).order(:id).map(&:title)
  end

  def test_model_filters_sql_and_lambda
    assert_equal %w[banana cherry], filtered(FilteredController, category: "zeta")
    assert_equal %w[banana Apple cherry apple], filtered(FilteredController, category: %w[alpha zeta])
    assert_equal %w[cherry], filtered(FilteredController, title_prefix: "ch")
  end

  def test_scope_name_shorthand
    since = Class.new(FilteredController) { filterable :since }
    assert_equal %w[Apple], filtered(since, since: "2026-01-02")

    klass = Class.new(ProductsController) { sortable :title_length }
    ids = build_controller(klass, sorting: [{ name: "title_length", direction: "desc" }])
          .send(:apply_sorting, ModelSortedProduct.all).map(&:id)
    assert_equal ModelSortedProduct.all.sort_by { [-_1.title.length, -_1.id] }.map(&:id), ids
  end

  class TypedController < ActionController::API
    include ListingKit::Filtering
    filterable :price_sql, :published_on, :title_sql
  end

  def test_typed_sql_filters_cast_and_reject_bad_values
    ModelSortedProduct.where(title: "cherry").update_all(price: 3, released_on: "2026-02-01")
    assert_equal %w[cherry], filtered(TypedController, price_sql: "3")
    assert_equal %w[cherry], filtered(TypedController, price_sql: ["3.0", "999"])
    assert_equal %w[cherry], filtered(TypedController, published_on: "2026-02-01")
    %w[abc 1abc].each do |bad|
      e = assert_raises(ListingKit::InvalidFilterValueError) { filtered(TypedController, price_sql: bad) }
      assert_equal "price_sql", e.name
    end
    assert_raises(ListingKit::InvalidFilterValueError) { filtered(TypedController, published_on: "not a date") }
  end

  def test_sql_filter_array_with_nil_matches_null_rows_like_a_column_filter
    ModelSortedProduct.where(title: "banana").update_all(released_on: nil)
    ModelSortedProduct.where(title: "cherry").update_all(released_on: "2026-02-01")
    column = ModelSortedProduct.where(released_on: [nil, "2026-02-01"]).order(:id).map(&:title)
    assert_equal column, filtered(TypedController, published_on: [nil, "2026-02-01"])
    assert_equal ModelSortedProduct.where(released_on: nil).order(:id).map(&:title),
                 filtered(TypedController, published_on: [nil])
  end

  def test_untyped_sql_filter_compares_strings
    assert_equal [], filtered(TypedController, title_sql: 0)
    assert_equal %w[cherry], filtered(TypedController, title_sql: "cherry")
  end

  def test_controller_filter_override
    override = Class.new(FilteredController) { filterable :category, sql: "LOWER(products.title)" }
    assert_equal %w[Apple apple], filtered(override, category: "apple")
  end

  def test_listing_filter_validation
    model = Class.new(ActiveRecord::Base) do
      self.table_name = "products"
      extend ListingKit::Model
    end
    assert_raises(ArgumentError) { model.listing_filter :nothing }
    assert_raises(ArgumentError) { model.listing_filter :both, ->(v) { all }, sql: "x" }
    assert_raises(ArgumentError) { model.listing_filter :bad, sql: "" }
    assert_raises(ArgumentError) { model.listing_filter :bad, "published_since" }
    assert_raises(ArgumentError) { model.listing_filter :bad, ->(v) { all }, type: :integer }
    assert_raises(ArgumentError) { model.listing_sort :bad, joins: :category }
    assert_raises(ArgumentError) { model.listing_sort :bad, type: :integer }
    assert_raises(ArgumentError) { model.listing_sort :bad, "by_title_length" }
    assert_raises(ArgumentError) { model.listing_sort :both, ->(d) { all }, sql: "x" }
    assert_raises(ArgumentError) { model.listing_sort :lambda_nulls, ->(d) { all }, nulls: :last }
    assert_raises(ArgumentError) { Class.new(FilteredController) { filterable :a, :b, sql: "x" } }
  end

  def test_lambda_arity_checked_at_declaration
    model = Class.new(ActiveRecord::Base) do
      self.table_name = "products"
      extend ListingKit::Model
    end
    assert_raises(ArgumentError) { model.listing_filter :none, -> { all } }
    assert_raises(ArgumentError) { model.listing_sort :two, ->(a, b) { all } }
    assert_raises(ArgumentError) { model.listing_filter :callable_object, Object.new.tap { |o| o.define_singleton_method(:call) { |_| } } }
    model.listing_filter :splat, ->(*args) { all }
    model.listing_sort :optional, ->(direction = "asc") { all }
    model.listing_filter :proc, proc { all }
  end

  def test_symbol_must_name_a_public_scope_or_class_method
    model = Class.new(ModelSortedProduct) do
      def self.secret(_value) = all
      private_class_method :secret
      listing_filter :hidden, :secret
      listing_filter :missing, :nope
    end
    klass = Class.new(FilteredController) { filterable :hidden, :missing }
    %i[hidden missing].each do |name|
      error = assert_raises(ArgumentError) do
        build_controller(klass, filters: { name => "x" }).send(:apply_filters, model.all)
      end
      assert_match(/public scope or class method/, error.message)
    end
  end

  def test_listing_sort_validation
    model = Class.new(ActiveRecord::Base) do
      self.table_name = "products"
      extend ListingKit::Model
    end
    assert_raises(ArgumentError) { model.listing_sort :nothing }
    assert_raises(ArgumentError) { model.listing_sort :bad, nulls: :middle }
    assert_raises(ArgumentError) { model.listing_sort :bad, sql: "" }
  end

  def test_model_footprint
    model = Class.new(ActiveRecord::Base) { self.table_name = "products" }
    before_singleton = model.singleton_methods
    before_instance = model.instance_methods + model.private_instance_methods
    model.extend(ListingKit::Model)
    added = model.singleton_methods - before_singleton
    expected = %i[listing_filter listing_filter_definitions listing_filter_definitions=
                  listing_sort listing_sort_definitions listing_sort_definitions=]
    assert_equal expected.sort, added.sort
    assert_empty (model.instance_methods + model.private_instance_methods) - before_instance
  end
end

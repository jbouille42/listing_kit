# frozen_string_literal: true

require "test_helper"

class ExpressionSortingTest < Minitest::Test
  class ProductsController < ActionController::API
    include ListingKit::Sorting
    sortable :title, sql: "LOWER(products.title)"
    sortable :category, sql: "product_categories.label", joins: :category
    sortable :release, sql: "COALESCE(products.released_on, products.created_on)", type: :date
    sortable :price
  end

  def setup
    super
    Product.delete_all
    ProductCategory.delete_all
    alpha = ProductCategory.create!(label: "alpha")
    zeta = ProductCategory.create!(label: "zeta")
    @ids = [
      Product.create!(title: "banana", price: 3, created_on: "2026-01-05", category: zeta),
      Product.create!(title: "Apple", price: 5, released_on: "2026-01-03", created_on: "2026-01-01", category: alpha),
      Product.create!(title: "cherry", price: 1, created_on: "2026-01-02", category: zeta),
      Product.create!(title: "apple", price: 2, released_on: "2026-01-04", created_on: "2026-01-01", category: alpha)
    ].map(&:id)
  end

  # Expected order given as positions in creation order (1-based).
  def ids(*positions) = positions.map { @ids[_1 - 1] }

  def sorted(klass, sorting = nil)
    params = sorting ? { sorting: sorting } : {}
    build_controller(klass, params).send(:apply_sorting, Product.all).map(&:id)
  end

  def test_lower_expression_with_primary_key_tie_breaker
    assert_equal ids(2, 4, 1, 3), sorted(ProductsController, [{ name: "title" }])
    assert_equal ids(3, 1, 4, 2), sorted(ProductsController, [{ name: "title", direction: "desc" }])
  end

  def test_joined_column
    assert_equal ids(2, 4, 1, 3), sorted(ProductsController, [{ name: "category" }])
    assert_equal ids(3, 1, 4, 2), sorted(ProductsController, [{ name: "category", direction: "desc" }])
  end

  def test_coalesce_expression
    assert_equal ids(3, 2, 4, 1), sorted(ProductsController, [{ name: "release" }])
  end

  def test_joins_applied_once_for_several_terms
    klass = Class.new(ProductsController) { sortable :category_title, sql: "product_categories.label || products.title", joins: :category }
    sql = build_controller(klass, sorting: [{ name: "category" }, { name: "title" }]).send(:apply_sorting, Product.all).to_sql
    assert_equal 1, sql.scan(/JOIN/i).size
  end

  def test_controller_expression_takes_priority_over_model_and_column
    model = Class.new(Product) do
      extend ListingKit::Model
      listing_sort :title, ->(dir) { order(price: dir) }
    end
    c = build_controller(ProductsController, sorting: [{ name: "title" }])
    assert_equal ids(2, 4, 1, 3), c.send(:apply_sorting, model.all).map(&:id)
    negated = Class.new(ProductsController) { sortable :price, sql: "-products.price", type: :decimal }
    assert_equal ids(2, 1, 4, 3), sorted(negated, [{ name: "price" }])
  end

  def test_sort_by_scopes_are_no_longer_used
    model = Class.new(Product) { scope :sort_by_ghost, ->(dir) { order(id: dir) } }
    klass = Class.new(ProductsController) { sortable :ghost }
    c = build_controller(klass, sorting: [{ name: "ghost" }])
    assert_raises(ListingKit::SortNotExistsError) { c.send(:apply_sorting, model.all) }
  end

  def test_subclass_redefinition_leaves_parent_untouched
    child = Class.new(ProductsController) { sortable :title, sql: "products.price" }
    assert_equal ids(3, 4, 1, 2), sorted(child, [{ name: "title" }])
    assert_equal ids(2, 4, 1, 3), sorted(ProductsController, [{ name: "title" }])
  end

  def test_defaults_can_target_expressions
    with_default = Class.new(ProductsController) { sortable :title, sql: "LOWER(products.title)", default: { title: :desc } }
    assert_equal ids(3, 1, 4, 2), sorted(with_default)
    ListingKit.config.sorting.default = { release: :asc }
    assert_equal ids(3, 2, 4, 1), sorted(ProductsController)
  end

  def test_sort_terms_describe_expression
    term = build_controller(ProductsController, sorting: [{ name: "release" }]).send(:sort_terms, Product.all).first
    assert_equal [:expression, "COALESCE(products.released_on, products.created_on)", nil],
                 [term.kind, term.sql, term.joins]
    assert_kind_of ActiveModel::Type::Date, term.type
    column = build_controller(ProductsController, sorting: [{ name: "price" }]).send(:sort_terms, Product.all).first
    assert_equal [:column, q("products.price")], [column.kind, column.sql]
    assert_kind_of ActiveModel::Type::Decimal, column.type
  end

  class NullsController < ActionController::API
    include ListingKit::Sorting
    sortable :published_at, nulls: :last
    sortable :published_first, sql: "products.published_at", type: :datetime, nulls: :first
  end

  def publish!
    Product.find(ids(2).first).update!(published_at: Time.utc(2026, 1, 1, 10))
    Product.find(ids(3).first).update!(published_at: Time.utc(2026, 1, 2, 10))
  end

  def test_nulls_last_on_column_in_both_directions
    publish!
    assert_equal ids(2, 3, 1, 4), sorted(NullsController, [{ name: "published_at" }])
    assert_equal ids(3, 2, 4, 1), sorted(NullsController, [{ name: "published_at", direction: "desc" }])
  end

  def test_nulls_first_on_expression_in_both_directions
    publish!
    assert_equal ids(1, 4, 2, 3), sorted(NullsController, [{ name: "published_first" }])
    assert_equal ids(4, 1, 3, 2), sorted(NullsController, [{ name: "published_first", direction: "desc" }])
  end

  def test_no_case_without_nulls_option
    sql = build_controller(ProductsController, sorting: [{ name: "price" }]).send(:apply_sorting, Product.all).to_sql
    refute_match(/CASE/, sql)
  end

  def test_invalid_declarations
    assert_raises(ArgumentError) { Class.new(ProductsController) { sortable :a, :b, sql: "x" } }
    assert_raises(ArgumentError) { Class.new(ProductsController) { sortable :a, sql: "x", type: "datetime" } }
    unknown = Class.new(ProductsController) { sortable :a, sql: "products.price", type: :nope }
    assert_raises(ArgumentError) { sorted(unknown, [{ name: "a" }]) }
    assert_raises(ArgumentError) { Class.new(ProductsController) { sortable :a, nulls: :middle } }
    assert_raises(ArgumentError) { Class.new(ProductsController) { sortable :a, sql: "" } }
  end
end

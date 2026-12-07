# frozen_string_literal: true

require "test_helper"

# Regressions found in review: time zones, nullable sorts without nulls:,
# DISTINCT relations, untyped numeric expressions, unparenthesized expressions.
class CursorEdgeCasesTest < Minitest::Test
  class ProductsController < ActionController::API
    include ListingKit::Controller
    sortable :published_at                                  # nullable column, no nulls:
    sortable :maybe, sql: "products.published_at"           # nullable expression, no nulls:
    sortable :happened, sql: "COALESCE(products.published_at, products.published_at)", type: :datetime
    sortable :title_ci, sql: "LOWER(products.title)"
    sortable :title_len, sql: "LENGTH(products.title)"      # numeric, no type:
    sortable :expensive, sql: "products.price > 2", type: :boolean
    sortable :published_last, sql: "products.published_at", type: :datetime, nulls: :last
    paginate page_size: 2, prev: true
  end

  CURSOR = Class.new(ProductsController) { paginate mode: :cursor }
  BASE = Time.utc(2026, 3, 1, 10)

  def setup
    super
    Product.delete_all
    %w[kiwi Apple fig banana cherry date elderberry grape].each_with_index do |title, i|
      Product.create!(title: title, price: i % 4, created_on: Date.new(2026, 1, 1),
                      published_at: i % 3 == 1 ? nil : BASE + i.minutes)
    end
  end

  def page(klass, params, relation = Product.all)
    build_controller(klass, params).send(:listing_for, relation)
  end

  # Forward to the end, then back to the start through prev cursors.
  def walk(sorting, relation = Product.all)
    pages = []
    cursor = nil
    loop do
      result = page(CURSOR, { sorting: sorting, cursor: cursor }.compact, relation)
      pages << result
      break unless (cursor = result.next_cursor)
    end
    forward = pages.flat_map { _1.records.map(&:id) }
    backward = pages.last.records.map(&:id)
    cursor = pages.last.prev_cursor
    while cursor
      result = page(CURSOR, { sorting: sorting, cursor: cursor }, relation)
      backward = result.records.map(&:id) + backward
      cursor = result.prev_cursor
    end
    [forward, backward]
  end

  def assert_walk(expected, sorting, relation = Product.all)
    forward, backward = walk(sorting, relation)
    assert_equal expected, forward, "forward #{sorting.inspect}"
    assert_equal expected, backward, "backward #{sorting.inspect}"
  end

  # The database's own order for a nullable column (its default NULL placement).
  def db_order(direction) = Product.order(published_at: direction, id: direction).ids

  def test_nullable_column_without_nulls_option_follows_database_order
    assert_walk db_order(:asc), [{ name: "published_at" }]
    assert_walk db_order(:desc), [{ name: "published_at", direction: "desc" }]
  end

  def test_nullable_expression_without_nulls_option_follows_database_order
    assert_walk db_order(:asc), [{ name: "maybe" }]
    assert_walk db_order(:desc), [{ name: "maybe", direction: "desc" }]
  end

  def test_untyped_numeric_expression
    expected = Product.all.sort_by { [_1.title.length, _1.id] }.map(&:id)
    assert_walk expected, [{ name: "title_len" }]
  end

  def test_boolean_expression_is_parenthesized
    expected = Product.all.sort_by { [_1.price > 2 ? 1 : 0, _1.id] }.map(&:id)
    assert_walk expected, [{ name: "expensive" }]
  end

  def test_datetime_expression_outside_utc
    previous_zone = Time.zone_default
    previous_tz = ENV["TZ"]
    Time.zone_default = Time.find_zone!("Europe/Paris")
    ENV["TZ"] = "America/New_York"
    Product.where(published_at: nil).update_all(published_at: BASE + 1.hour)
    expected = Product.order(:published_at, :id).ids
    assert_walk expected, [{ name: "happened" }]
  ensure
    Time.zone_default = previous_zone
    ENV["TZ"] = previous_tz
  end

  def test_distinct_relation_with_expression_and_nulls_sorts
    distinct = Product.distinct
    expected = Product.all.sort_by { [_1.title.downcase, _1.id] }.map(&:id)
    assert_equal expected.first(2), page(ProductsController, { sorting: [{ name: "title_ci" }] }, distinct).records.map(&:id)
    assert_walk expected, [{ name: "title_ci" }], distinct

    nulls_last = Product.all.sort_by { [_1.published_at ? 0 : 1, _1.published_at || BASE, _1.id] }.map(&:id)
    assert_equal nulls_last.first(2),
                 page(ProductsController, { sorting: [{ name: "published_last" }] }, distinct).records.map(&:id)
    assert_walk nulls_last, [{ name: "published_last" }], distinct
  end

  def test_type_accepts_adapter_types_and_instances
    klass = Class.new(CURSOR) { sortable :custom, sql: "products.price", type: ActiveRecord::Type::Decimal.new }
    expected = Product.order(:price, :id).ids
    assert_walk_with(klass, expected, [{ name: "custom" }])
  end

  private

  def assert_walk_with(klass, expected, sorting)
    ids = []
    cursor = nil
    loop do
      result = page(klass, { sorting: sorting, cursor: cursor }.compact)
      ids.concat(result.records.map(&:id))
      break unless (cursor = result.next_cursor)
    end
    assert_equal expected, ids
  end
end

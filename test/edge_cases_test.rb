# frozen_string_literal: true

require "test_helper"

# Paths found uncovered by SimpleCov: configuration guards, token edge cases,
# low-level helpers, DISTINCT variants and filter value types.
class EdgeCasesTest < Minitest::Test
  class ItemsController < ActionController::API
    include ListingKit::Controller
    sortable :price, :title, :released_on
    filterable :price
    paginate mode: :cursor, page_size: 2, prev: true
  end

  OFFSET = Class.new(ItemsController) { paginate mode: :offset }

  def setup
    super
    Product.delete_all
    %w[kiwi apple fig banana cherry].each_with_index do |t, i|
      Product.create!(title: t, price: i, released_on: Date.new(2026, 1, 1) + i)
    end
  end

  def list(klass, params = {}, relation = Product.all) = build_controller(klass, params).send(:listing_for, relation)

  def forged(values, fingerprint) = ListingKit::Cursor.encode(direction: :next, values: values, fingerprint: fingerprint)

  # --- configuration

  def test_configuration_guards
    assert_raises(ArgumentError) { ListingKit.config.sorting.default = "id" }
    assert_raises(ArgumentError) { ListingKit.config.pagination.mode = 1 }
    assert_raises(ArgumentError) { ListingKit.config.pagination.cursor.secret = "" }
  end

  def test_secret_defaults_to_rails_secret_key_base
    rails = Module.new do
      def self.application = Struct.new(:secret_key_base).new("from-rails")
    end
    Object.const_set(:Rails, rails)
    assert_equal "from-rails", ListingKit.config.pagination.cursor.secret
    token = list(ItemsController, sorting: [{ name: "price" }]).next_cursor
    assert_includes token, "."

    def rails.application = Object.new.tap { |app| def app.secret_key_base = raise("no secret") }
    assert_nil ListingKit.config.pagination.cursor.secret
  ensure
    Object.send(:remove_const, :Rails) if Object.const_defined?(:Rails) && Object.const_get(:Rails) == rails
  end

  # --- tokens

  def test_signed_token_without_a_configured_secret_is_rejected
    assert_raises(ListingKit::InvalidCursorError) do
      list(ItemsController, sorting: [{ name: "price" }], cursor: "#{forged([1, 1], "price:asc:,id:asc:")}.c2ln")
    end
  end

  def test_truncated_encrypted_token_is_rejected
    ListingKit.configure do |c|
      c.pagination.cursor.secret = "s3cret"
      c.pagination.cursor.encrypt = true
    end
    assert_raises(ListingKit::InvalidCursorError) { list(ItemsController, cursor: ListingKit::Cursor.base64url_encode("short")) }
  end

  def test_out_of_range_and_infinite_cursor_values_are_rejected
    [["Infinity", 1], ["1", "9" * 40]].each do |values|
      assert_raises(ListingKit::InvalidCursorError, values.inspect) do
        list(ItemsController, sorting: [{ name: "price" }], cursor: forged(values, "price:asc:,id:asc:"))
      end
    end
  end

  def test_untyped_date_expression_round_trips
    klass = Class.new(ItemsController) { sortable :release, sql: "products.released_on" }
    ids = []
    cursor = nil
    loop do
      result = list(klass, { sorting: [{ name: "release", direction: "desc" }], cursor: cursor }.compact)
      ids.concat(result.map(&:id))
      break unless (cursor = result.next_cursor)
    end
    assert_equal Product.order(released_on: :desc, id: :desc).ids, ids
  end

  def test_several_unselected_sort_values_are_looked_up_together
    sorting = [{ name: "title" }, { name: "price" }]
    first = list(ItemsController, { sorting: sorting }, Product.select(:id))
    second = list(ItemsController, { sorting: sorting, cursor: first.next_cursor }, Product.select(:id))
    assert_equal Product.order(:title, :price, :id).ids.first(4), (first.to_a + second.to_a).map(&:id)
  end

  def test_last_page_fallback_without_more_rows
    klass = Class.new(ItemsController) { paginate page_size: 10 }
    Product.where.not(id: Product.order(:price).limit(2).ids).delete_all
    cursor = forged([99, 99], "price:asc:,id:asc:")
    result = list(klass, sorting: [{ name: "price" }], cursor: cursor)
    assert_equal Product.order(:price, :id).ids, result.map(&:id)
    assert_nil result.prev_cursor
    assert_nil result.next_cursor
  end

  # --- low-level helpers

  def test_apply_pagination_helpers_called_directly
    offset = build_controller(OFFSET, page_number: "2").send(:apply_offset_pagination, Product.order(:id))
    assert_equal Product.order(:id).offset(2).limit(2).ids, offset.ids
    cursor = build_controller(ItemsController).send(:apply_cursor_pagination, Product.all)
    assert_equal Product.order(:id).limit(2).ids, cursor.ids
  end

  def test_each_without_a_block_returns_an_enumerator
    result = list(ItemsController)
    enum = result.each
    assert_kind_of Enumerator, enum
    assert_equal 2, enum.size
  end

  # --- definitions

  def test_adjustments_on_a_lambda_definition_raise
    model = Class.new(Product) do
      extend ListingKit::Model
      listing_sort :cheap, ->(dir) { order(price: dir) }
    end
    klass = Class.new(OFFSET) { sortable :cheap, nulls: :last }
    assert_raises(ArgumentError) { list(klass, { sorting: [{ name: "cheap" }] }, model.all) }
  end

  def test_model_listing_filter_joins_without_sql_is_rejected
    model = Class.new(Product) { extend ListingKit::Model }
    assert_raises(ArgumentError) { model.listing_filter :x, joins: :category }
  end

  def test_extending_twice_keeps_definitions
    model = Class.new(Product) do
      extend ListingKit::Model
      listing_sort :cheap, ->(dir) { order(price: dir) }
      extend ListingKit::Model
    end
    assert model.listing_sort_definitions.key?("cheap")
  end

  # --- filter values

  class IntegerModel < ActiveRecord::Base
    self.table_name = "products"
    extend ListingKit::Model
    listing_filter :n, sql: "products.price", type: :integer
  end

  class IntegerController < ActionController::API
    include ListingKit::Filtering
    filterable :n
  end

  def int_filter(value) = build_controller(IntegerController, filters: { n: value }).send(:apply_filters, IntegerModel.all).map(&:id)

  def test_integer_sql_filter_values
    assert_equal Product.where(price: 2).ids, int_filter("2")
    assert_raises(ListingKit::InvalidFilterValueError) { int_filter("1.5") }
    assert_raises(ListingKit::InvalidFilterValueError) { int_filter("9" * 40) }
    assert_empty int_filter([])
  end

  # --- DISTINCT variants

  def test_distinct_with_column_lambda_and_custom_select
    lambda_model = Class.new(Product) do
      extend ListingKit::Model
      listing_sort :cheap, ->(dir) { order(price: dir) }
    end
    lambda_klass = Class.new(OFFSET) { sortable :cheap }
    assert_equal Product.order(:price).ids.first(2), list(lambda_klass, { sorting: [{ name: "cheap" }] }, lambda_model.distinct).map(&:id)

    assert_equal Product.order(:price).ids.first(2), list(OFFSET, { sorting: [{ name: "price" }] }, Product.distinct).map(&:id)

    expression = Class.new(OFFSET) { sortable :lower_title, sql: "LOWER(products.title)" }
    records = list(expression, { sorting: [{ name: "lower_title" }] }, Product.distinct.select(:id, :title)).to_a
    assert_equal Product.order(:title).ids.first(2), records.map(&:id)
    refute records.first.has_attribute?(:price)
  end
end

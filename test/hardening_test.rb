# frozen_string_literal: true

require "test_helper"

# Regressions from the holistic review and the documentation audit.
class HardeningTest < Minitest::Test
  class ProductsController < ActionController::API
    include ListingKit::Controller
    sortable :price, :title
    sortable :title_len, sql: "LENGTH(products.title)"
    sortable :lower_title, sql: "LOWER(products.title)"
    paginate mode: :cursor, page_size: 2
  end

  def setup
    super
    Product.delete_all
    %w[kiwi apple fig banana cherry].each_with_index { |t, i| Product.create!(title: t, price: i % 3) }
  end

  def walk(klass, params, relation = Product.all)
    ids = []
    cursor = nil
    20.times do
      result = build_controller(klass, params.merge(cursor: cursor).compact).send(:listing_for, relation)
      ids.concat(result.records.map(&:id))
      return ids unless (cursor = result.next_cursor)
    end
    flunk "cursor walk did not terminate: #{ids.inspect}"
  end

  def token(values, fingerprint)
    ListingKit::Cursor.encode(direction: :next, values: values, fingerprint: fingerprint)
  end

  # --- select leaving out sorted columns / internal columns in JSON

  def test_select_without_the_sorted_column_walks_correctly
    expected = Product.order(:price, :id).ids
    assert_equal expected, walk(ProductsController, { sorting: [{ name: "price" }] }, Product.select(:id, :title))
  end

  def test_select_without_the_primary_key_raises_a_clear_error
    error = assert_raises(ArgumentError) do
      walk(ProductsController, { sorting: [{ name: "price" }] }, Product.select(:title, :price))
    end
    assert_match(/primary key/, error.message)
  end

  def test_records_carry_no_internal_columns
    result = build_controller(ProductsController, sorting: [{ name: "lower_title" }]).send(:listing_for, Product.all)
    keys = result.as_json["list"].flat_map(&:keys).uniq
    assert_empty keys.grep(/listing_kit/)
    assert_equal Product.all.sort_by { [_1.title.downcase, _1.id] }.map(&:id),
                 walk(ProductsController, sorting: [{ name: "lower_title" }])
  end

  # --- forged tokens

  def test_signed_tokens_reject_tampering
    ListingKit.config.pagination.cursor.secret = "s3cret"
    result = build_controller(ProductsController, sorting: [{ name: "title_len" }]).send(:listing_for, Product.all)
    good = result.next_cursor
    assert_includes good, "."
    assert walk(ProductsController, sorting: [{ name: "title_len" }]).size == 5
    forged = token(["abc", 1], "title_len:asc:,id:asc:")
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "title_len" }], cursor: forged).send(:listing_for, Product.all)
    end
    tampered = good.sub(/.\z/) { |c| c == "A" ? "B" : "A" }
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "title_len" }], cursor: tampered).send(:listing_for, Product.all)
    end
  end

  def test_encrypted_tokens_are_unreadable_and_tamper_proof
    ListingKit.configure do |c|
      c.pagination.cursor.secret = "s3cret"
      c.pagination.cursor.encrypt = true
    end
    result = build_controller(ProductsController, sorting: [{ name: "price" }]).send(:listing_for, Product.all)
    token = result.next_cursor
    refute_includes token, "."
    decoded = ListingKit::Cursor.base64url_decode(token)
    refute_includes decoded, "price"
    refute_includes decoded, "next"
    assert_equal Product.order(:price, :id).ids, walk(ProductsController, sorting: [{ name: "price" }])

    tampered = token.sub(/.\z/) { |c| c == "A" ? "B" : "A" }
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "price" }], cursor: tampered).send(:listing_for, Product.all)
    end
    plain = token(["1", 1], "price:asc:,id:asc:")
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "price" }], cursor: plain).send(:listing_for, Product.all)
    end
  end

  def test_configurable_digest
    ListingKit.config.pagination.cursor.secret = "s3cret"
    sha256 = build_controller(ProductsController, sorting: [{ name: "price" }]).send(:listing_for, Product.all).next_cursor
    assert_equal 22, sha256.split(".").last.size # 16 bytes

    ListingKit.config.pagination.cursor.digest = :sha384
    sha384 = build_controller(ProductsController, sorting: [{ name: "price" }]).send(:listing_for, Product.all).next_cursor
    assert_equal 32, sha384.split(".").last.size # 24 bytes
    assert_equal Product.order(:price, :id).ids, walk(ProductsController, sorting: [{ name: "price" }])
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "price" }], cursor: sha256).send(:listing_for, Product.all)
    end

    ListingKit.config.pagination.cursor.digest = :sha512
    ListingKit.config.pagination.cursor.encrypt = true
    assert_equal Product.order(:price, :id).ids, walk(ProductsController, sorting: [{ name: "price" }])

    assert_raises(ArgumentError) { ListingKit.config.pagination.cursor.digest = :md5 }
  end

  def test_encryption_requires_a_secret
    ListingKit.config.pagination.cursor.encrypt = true
    error = assert_raises(ArgumentError) do
      build_controller(ProductsController, sorting: [{ name: "price" }]).send(:listing_for, Product.all)
    end
    assert_match(/secret/, error.message)
  end

  def test_non_finite_cursor_values_are_rejected
    json = %({"d":"next","v":[1e400,1],"o":"price:asc:,id:asc:"})
    forged = ListingKit::Cursor.base64url_encode(json)
    assert_raises(ListingKit::InvalidCursorError) do
      build_controller(ProductsController, sorting: [{ name: "price" }], cursor: forged).send(:listing_for, Product.all)
    end
  end

  def test_cursor_kinds_are_validated
    [%({"d":"next","v":[1],"o":"id:asc:","k":["bogus"]}), %({"d":"next","v":[1],"o":"id:asc:","k":[null,null]})].each do |json|
      assert_raises(ListingKit::InvalidCursorError) { ListingKit::Cursor.decode(ListingKit::Cursor.base64url_encode(json)) }
    end
  end

  # --- numeric and boolean filter values

  class NumbersModel < ActiveRecord::Base
    self.table_name = "products"
    extend ListingKit::Model
    listing_filter :pf, sql: "products.price", type: :float
    listing_filter :pd, sql: "products.price", type: :decimal
    listing_filter :flag, sql: "products.price > 1", type: :boolean
  end

  class NumbersController < ActionController::API
    include ListingKit::Filtering
    filterable :pf, :pd, :flag
  end

  def filter(params) = build_controller(NumbersController, filters: params).send(:apply_filters, NumbersModel.all).to_a

  def test_huge_or_non_finite_numbers_are_invalid_filter_values
    [{ pf: "1e400" }, { pd: "1e99999999" }, { pf: "NaN" }, { pd: "1" + ("0" * 400) }].each do |params|
      assert_raises(ListingKit::InvalidFilterValueError, params.inspect) { filter(params) }
    end
    assert_equal Product.where(price: 2).count, filter(pd: "2").size
  end

  def test_boolean_filter_values_must_be_booleans
    assert_raises(ListingKit::InvalidFilterValueError) { filter(flag: "garbage") }
    filter(flag: "true")
    filter(flag: "0")
  end

  # --- controller DSL

  def test_controller_dsl_rejects_lambdas_as_names
    assert_raises(ArgumentError) { Class.new(ProductsController) { sortable :pop, ->(d) { order(price: d) } } }
    assert_raises(ArgumentError) { Class.new(ProductsController) { filterable :pop, ->(v) { all } } }
  end

  def test_controller_adjustments_without_sql_raise_at_request
    klass = Class.new(ProductsController) do
      sortable :price, joins: :category
      paginate mode: :offset
    end
    assert_raises(ArgumentError) { build_controller(klass, sorting: [{ name: "price" }]).send(:listing_for, Product.all) }

    typed = Class.new(ActionController::API) do
      include ListingKit::Filtering
      filterable :title, type: :integer
    end
    assert_raises(ArgumentError) { build_controller(typed, filters: { title: "x" }).send(:apply_filters, Product.all) }
  end

  def test_default_nil_resets_to_the_global_default
    parent = Class.new(ProductsController) { sortable default: { price: :desc } }
    child = Class.new(parent) { sortable default: nil }
    assert_nil child.listing_default_sort
  end

  def test_expression_named_like_the_primary_key_keeps_a_real_tie_breaker
    klass = Class.new(ProductsController) { sortable :id, sql: "products.price" }
    terms = build_controller(klass, sorting: [{ name: "id" }]).send(:sort_terms, Product.all)
    assert_equal [[:expression, "id"], [:column, "id"]], terms.map { [_1.kind, _1.name] }
    expected = Product.order(:price, :id).ids
    assert_equal expected, walk(klass, sorting: [{ name: "id" }])
  end

  def test_kinds_constant_does_not_leak
    refute ListingKit.const_defined?(:KINDS, false)
  end
end

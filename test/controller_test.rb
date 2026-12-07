# frozen_string_literal: true

require "test_helper"

class ControllerTest < Minitest::Test
  class ItemsController < ActionController::API
    include ListingKit::Controller
    filterable :parent_id
    sortable :id, default: { id: :desc }
    paginate page_size: 2, total: true
  end

  def setup
    super
    Category.create!(label: "Alpha", parent_id: 1)
    Category.create!(label: "beta", parent_id: 1)
    Category.create!(label: "Gamma", parent_id: 2)
  end

  def list(klass, params = {}) = build_controller(klass, params).send(:listing_for, Category.all)

  def test_offset_contract_with_total
    json = list(ItemsController, filters: { parent_id: "1" }).as_json
    assert_equal %w[page_number page_size page_count total_count list], json.keys
    assert_equal [1, 2, 1, 2], json.values_at("page_number", "page_size", "page_count", "total_count")
    assert_equal %w[beta Alpha], json["list"].map { _1["label"] }
  end

  def test_offset_default_has_no_total
    plain = Class.new(ActionController::API) { include ListingKit::Controller }
    assert_equal %w[page_number page_size has_next_page list], list(plain).as_json.keys
  end

  def test_offset_without_total_keys
    json = list(Class.new(ItemsController) { paginate total: false }).as_json
    assert_equal %w[page_number page_size has_next_page list], json.keys
    assert_equal true, json["has_next_page"]
  end

  def test_cursor_keys_by_option
    cursor = Class.new(ItemsController) { paginate mode: :cursor, total: false }
    json = list(cursor).as_json
    assert_equal %w[page_size next_cursor list], json.keys
    assert_equal %w[Gamma beta], json["list"].map { _1["label"] }
    full = Class.new(cursor) { paginate prev: true, total: true }
    assert_equal %w[page_size next_cursor prev_cursor total_count list], list(full).as_json.keys
  end

  def test_cursor_listing_follows_requested_sort_and_filters
    cursor = Class.new(ItemsController) { paginate mode: :cursor, total: false }
    json = list(cursor, filters: { parent_id: "1" }, sorting: [{ name: "id" }]).as_json
    assert_equal %w[Alpha beta], json["list"].map { _1["label"] }
    assert_nil json["next_cursor"]
  end

  def test_render_json_matches_as_json
    r = list(ItemsController)
    assert_equal JSON.parse(ActiveSupport::JSON.encode(r)), r.as_json
  end

  def test_result_is_a_collection_of_the_page_records
    r = list(ItemsController)
    assert_kind_of Enumerable, r
    assert_equal %w[Gamma beta], r.map(&:label)
    assert_equal [2, false, %w[Gamma beta]], [r.size, r.empty?, r.to_a.map(&:label)]
    assert_equal "beta", r.last.label
    assert_equal %w[Gamma beta], Array(r).map(&:label)
  end

  def test_wrap_puts_serialized_records_in_the_envelope
    r = list(ItemsController)
    wrapped = r.wrap(r.map { { "name" => _1.label } })
    assert_equal({ page_number: 1, page_size: 2, page_count: 2, total_count: 3,
                   list: [{ "name" => "Gamma" }, { "name" => "beta" }] }, wrapped)
    custom = Class.new(ItemsController) { listing_serializer ->(res) { { data: res.records, meta: { total: res.total_count } } } }
    assert_equal({ data: [1, 2], meta: { total: 3 } }, list(custom).wrap([1, 2]))
  end

  def test_result_readers
    r = list(ItemsController)
    assert_equal [1, 2, 2, 3, nil, nil, nil, false],
                 [r.page_number, r.page_size, r.page_count, r.total_count, r.has_next_page,
                  r.next_cursor, r.prev_cursor, r.cursor?]
    assert_equal %w[Gamma beta], r.records.map(&:label)
  end

  def test_as_json_passes_options_to_records
    assert_equal [{ "label" => "Gamma" }, { "label" => "beta" }], list(ItemsController).as_json(only: :label)["list"]
  end

  def test_global_and_controller_serializer
    ListingKit.config.serializer = ->(r) { { data: r.records, meta: { total: r.total_count } } }
    assert_equal({ "total" => 3 }, list(ItemsController).as_json["meta"])
    custom = Class.new(ItemsController) { listing_serializer ->(r) { { count: r.total_count } } }
    assert_equal({ "count" => 3 }, list(custom).as_json)
    assert_equal({ "count" => 3 }, list(Class.new(custom)).as_json)
  end

  def test_invalid_serializer
    assert_raises(ArgumentError) { Class.new(ItemsController) { listing_serializer Object.new } }
  end

  def test_undeclared_is_set_per_domain
    lenient_filters = Class.new(ItemsController) { filterable undeclared: :ignore }
    assert_equal 3, list(lenient_filters, filters: { label: "x" }).total_count
    assert_raises(ListingKit::SortNotAllowedError) { list(lenient_filters, sorting: [{ name: "label" }]) }

    ListingKit.config.sorting.undeclared = :ignore
    assert_equal 3, list(ItemsController, sorting: [{ name: "label" }]).total_count
    assert_raises(ListingKit::FilterNotAllowedError) { list(ItemsController, filters: { label: "x" }) }
  end

  module CountOptions
    def new(...)
      Thread.current[:listing_kit_options_built] += 1 if Thread.current[:listing_kit_options_built]
      super
    end
  end
  ListingKit::PaginationOptions.singleton_class.prepend(CountOptions)

  def test_pagination_options_built_once_per_listing
    [ItemsController, Class.new(ItemsController) { paginate mode: :cursor }].each do |klass|
      Thread.current[:listing_kit_options_built] = 0
      list(klass)
      assert_equal 1, Thread.current[:listing_kit_options_built], klass.name.inspect
    end
  ensure
    Thread.current[:listing_kit_options_built] = nil
  end

  def test_listing_methods_are_not_actions
    names = %w[listing_for apply_filters apply_sorting sort_terms apply_pagination paginate_records]
    assert_empty ItemsController.action_methods.to_a & names
  end
end

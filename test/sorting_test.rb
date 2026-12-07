# frozen_string_literal: true

require "test_helper"

class SortingTest < Minitest::Test
  class SortController < ActionController::API
    include ListingKit::Sorting
    sortable :id, :label, :position, :popularity, :ghost
  end

  def setup
    super
    Category.create!(label: "beta", position: 3)
    Category.create!(label: "Alpha", position: 1)
    Category.create!(label: "Gamma", position: 2)
  end

  def sort(klass, sorting)
    build_controller(klass, sorting: sorting).send(:apply_sorting, Category.all).pluck(:label)
  end

  def order_sql(klass, params = {})
    build_controller(klass, params).send(:apply_sorting, Category.all).to_sql[/ORDER BY.*/]
  end

  def test_column_sort_and_direction_normalization
    assert_equal %w[Gamma Alpha beta], sort(SortController, [{ name: "id", direction: " DESC " }])
    assert_equal %w[Alpha Gamma beta], sort(SortController, [{ name: "position", direction: "bogus" }])
  end

  def test_scope_takes_priority_over_column
    assert_equal %w[Alpha beta Gamma], sort(SortController, [{ name: "label" }])
  end

  def test_non_column_scope
    assert_equal %w[beta Gamma Alpha], sort(SortController, [{ name: "popularity", direction: "desc" }])
  end

  def test_multiple_keys_keep_order
    Category.create!(label: "Delta", position: 1)
    assert_equal %w[Delta Alpha Gamma beta],
                 sort(SortController, [{ name: "position" }, { name: "id", direction: "desc" }])
  end

  def test_indexed_hash_param
    params = { "1" => { name: "id", direction: "desc" }, "0" => { name: "position" } }
    assert_equal %w[Alpha Gamma beta], sort(SortController, params)
  end

  def test_indexed_keys_are_decimal_then_non_numeric_by_name
    params = { "010" => { name: "position" }, "9" => { name: "id", direction: "desc" } }
    assert_equal "ORDER BY #{q("categories.id")} DESC, #{q("categories.position")} ASC",
                 order_sql(SortController, sorting: params)
    params = { "b" => { name: "position" }, "a" => { name: "id", direction: "desc" }, "0" => { name: "label" } }
    assert_match(/\AORDER BY LOWER\(label\) ASC, #{Regexp.escape(q("categories.id"))} DESC, #{Regexp.escape(q("categories.position"))} ASC/,
                 order_sql(SortController, sorting: params))
  end

  def test_string_param_and_malformed_entries_ignored
    assert_equal "ORDER BY #{q("categories.id")} ASC", order_sql(SortController, sorting: "id")
    assert_equal %w[Gamma Alpha beta], sort(SortController, ["id", { direction: "asc" }, { name: "id", direction: "desc" }])
  end

  def test_undeclared_raises_or_is_ignored
    klass = Class.new(ActionController::API) do
      include ListingKit::Sorting
      sortable :id
    end
    e = assert_raises(ListingKit::SortNotAllowedError) { sort(klass, [{ name: "position" }]) }
    assert_equal "position", e.name
    klass.sortable undeclared: :ignore
    assert_equal %w[Gamma Alpha beta], sort(klass, [{ name: "position" }, { name: "id", direction: "desc" }])
  end

  def test_declared_unknown_raises
    assert_raises(ListingKit::SortNotExistsError) { sort(SortController, [{ name: "ghost" }]) }
  end

  def test_controller_default_then_global_default_then_disabled
    assert_equal "ORDER BY #{q("categories.id")} ASC", order_sql(SortController)
    ListingKit.config.sorting.default = { id: :desc }
    assert_equal %w[Gamma Alpha beta], sort(SortController, nil)
    with_default = Class.new(SortController) { sortable default: { position: :asc } }
    assert_equal %w[Alpha Gamma beta], sort(with_default, nil)
    disabled = Class.new(SortController) { sortable default: false }
    assert_nil order_sql(disabled)
    assert_nil order_sql(Class.new(disabled))
  end

  def test_global_default_can_be_disabled
    ListingKit.config.sorting.default = false
    assert_nil order_sql(SortController)
  end

  def test_primary_key_tie_breaker_follows_last_direction
    assert_equal "ORDER BY #{q("categories.position")} ASC, #{q("categories.id")} ASC",
                 order_sql(SortController, sorting: [{ name: "position" }])
    assert_equal "ORDER BY #{q("categories.position")} DESC, #{q("categories.id")} DESC",
                 order_sql(SortController, sorting: [{ name: "position", direction: "desc" }])
    assert_equal "ORDER BY LOWER(label) ASC, #{q("categories.id")} ASC",
                 order_sql(SortController, sorting: [{ name: "label" }])
  end

  def test_no_duplicate_primary_key_in_order
    assert_equal "ORDER BY #{q("categories.id")} DESC, #{q("categories.position")} ASC",
                 order_sql(SortController, sorting: [{ name: "id", direction: "desc" }, { name: "position" }])
  end

  def test_tie_breaker_on_controller_default
    with_default = Class.new(SortController) { sortable default: { position: :desc } }
    assert_equal "ORDER BY #{q("categories.position")} DESC, #{q("categories.id")} DESC", order_sql(with_default)
  end

  def test_sorting_replaces_an_existing_order_on_the_relation
    ordered = Category.order(label: :desc)
    requested = build_controller(SortController, sorting: [{ name: "position" }]).send(:apply_sorting, ordered)
    assert_equal %w[Alpha Gamma beta], requested.pluck(:label)
    assert_equal Category.order(:id).pluck(:label), build_controller(SortController).send(:apply_sorting, ordered).pluck(:label)
  end

  def test_disabled_default_keeps_the_relation_order
    disabled = Class.new(SortController) { sortable default: false }
    ordered = Category.order(label: :desc)
    assert_equal ordered.pluck(:label), build_controller(disabled).send(:apply_sorting, ordered).pluck(:label)
  end

  def test_requested_sort_replaces_default
    with_default = Class.new(SortController) { sortable default: { position: :asc } }
    assert_equal %w[Gamma Alpha beta], sort(with_default, [{ name: "id", direction: "desc" }])
  end

  def test_global_default_not_required_in_sortable_but_must_exist
    klass = Class.new(ActionController::API) { include ListingKit::Sorting }
    ListingKit.config.sorting.default = { position: :desc }
    assert_equal %w[beta Gamma Alpha], sort(klass, nil)
    ListingKit.config.sorting.default = { nope: :asc }
    assert_raises(ListingKit::SortNotExistsError) { sort(klass, nil) }
  end

  def test_controller_default_must_be_declared
    assert_raises(ArgumentError) { Class.new(SortController) { sortable default: { created_at: :asc } } }
    assert_raises(ArgumentError) { Class.new(SortController) { sortable default: { id: :up } } }
  end

  def test_sort_terms_expose_kind
    c = build_controller(SortController, sorting: [{ name: "label" }, { name: "id", direction: "desc" }])
    terms = c.send(:sort_terms, Category.all)
    assert_equal [["label", :asc, :lambda], ["id", :desc, :column]], terms.map { [_1.name, _1.direction, _1.kind] }
  end

  def test_custom_sorting_param_name
    ListingKit.config.sorting.param = :order
    c = build_controller(SortController, order: [{ name: "id", direction: "desc" }])
    assert_equal %w[Gamma Alpha beta], c.send(:apply_sorting, Category.all).pluck(:label)
  end

  def test_siblings_isolated
    a = Class.new(SortController) { sortable :created_at, default: { created_at: :desc } }
    b = Class.new(SortController) { sortable default: { id: :asc } }
    refute_includes b.listing_sorts, "created_at"
    refute_includes SortController.listing_sorts, "created_at"
    assert_equal({ id: :asc }, b.listing_default_sort)
    assert_equal({ created_at: :desc }, a.listing_default_sort)
    assert_nil SortController.listing_default_sort
  end
end

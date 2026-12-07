# frozen_string_literal: true

require "test_helper"

class FilteringTest < Minitest::Test
  class FiltersController < ActionController::API
    include ListingKit::Filtering
    filterable :parent_id, :search, :label, :ghost
  end

  class SiblingController < ActionController::API
    include ListingKit::Filtering
    filterable :label
  end

  class ChildController < FiltersController
    filterable :position
  end

  def setup
    super
    Category.create!(label: "Alpha", parent_id: 1)
    Category.create!(label: "beta", parent_id: 1)
    Category.create!(label: "Gamma", parent_id: 2)
  end

  def labels(rel) = rel.order(:id).pluck(:label)
  def filter(klass, filters) = build_controller(klass, filters: filters).send(:apply_filters, Category.all)

  def test_column_filter_scalar_and_array
    assert_equal %w[Alpha beta], labels(filter(FiltersController, parent_id: "1"))
    assert_equal %w[Alpha beta Gamma], labels(filter(FiltersController, parent_id: %w[1 2]))
  end

  def test_scope_filter
    assert_equal %w[Gamma], labels(filter(FiltersController, search: "amm"))
  end

  class CaseInsensitiveCategory < Category
    listing_filter :label, ->(value) { where("LOWER(label) = ?", value.downcase) }
  end

  class LabelController < ActionController::API
    include ListingKit::Filtering
    filterable :label
  end

  def test_model_filter_takes_priority_over_column
    c = build_controller(LabelController, filters: { label: "ALPHA" })
    assert_equal %w[Alpha], labels(c.send(:apply_filters, CaseInsensitiveCategory.all))
    # Without the model filter: plain column equality (case rules of the database collation).
    assert_equal Category.where(label: "ALPHA").order(:id).pluck(:label), labels(filter(LabelController, label: "ALPHA"))
  end

  def test_filter_by_scopes_are_no_longer_used
    model = Class.new(Category) { scope :filter_by_ghost, ->(_v) { all } }
    c = build_controller(FiltersController, filters: { ghost: "x" })
    assert_raises(ListingKit::FilterNotExistsError) { c.send(:apply_filters, model.all) }
  end

  def test_no_filters_param_returns_relation
    assert_equal 3, build_controller(FiltersController).send(:apply_filters, Category.all).count
  end

  def test_non_hash_filters_param_is_ignored
    assert_equal 3, filter(FiltersController, "foo").count
  end

  def test_undeclared_raises_by_default
    e = assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, position: "1") }
    assert_equal "position", e.name
  end

  def test_undeclared_ignored_globally_and_per_controller
    ListingKit.config.filtering.undeclared = :ignore
    assert_equal 3, filter(FiltersController, position: "1").count
    ListingKit.reset_config!
    klass = Class.new(FiltersController) { filterable undeclared: :ignore }
    assert_equal 2, filter(klass, position: "1", parent_id: "1").count
    assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, position: "1") }
  end

  def test_ignore_mode_with_unpermitted_raise
    ActionController::Parameters.action_on_unpermitted_parameters = :raise
    ListingKit.config.filtering.undeclared = :ignore
    assert_equal 2, filter(FiltersController, position: "1", parent_id: "1").count
  ensure
    ActionController::Parameters.action_on_unpermitted_parameters = false
  end

  def test_declared_but_unknown_raises_even_in_ignore_mode
    ListingKit.config.filtering.undeclared = :ignore
    e = assert_raises(ListingKit::FilterNotExistsError) { filter(FiltersController, ghost: "x") }
    assert_equal "ghost", e.name
  end

  def test_nested_hash_value_rejected
    assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, label: { a: "b" }) }
    assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, label: [{ a: "b" }]) }
  end

  def test_nested_hash_rejected_with_our_error_when_unpermitted_raise
    ActionController::Parameters.action_on_unpermitted_parameters = :raise
    assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, label: { a: "b" }) }
  ensure
    ActionController::Parameters.action_on_unpermitted_parameters = false
  end

  def test_uploaded_file_rejected
    file = Rack::Test::UploadedFile.new(StringIO.new("x"), original_filename: "x.txt")
    assert_raises(ListingKit::FilterNotAllowedError) { filter(FiltersController, label: file) }
  end

  def test_inheritance_and_siblings_isolated
    assert_equal %w[parent_id search label ghost position], ChildController.listing_filters
    assert_equal %w[label], SiblingController.listing_filters
    assert_equal %w[parent_id search label ghost], FiltersController.listing_filters
    assert_raises(ListingKit::FilterNotAllowedError) { filter(SiblingController, parent_id: "1") }
  end

  def test_custom_filters_param_name
    ListingKit.config.filtering.param = :f
    c = build_controller(FiltersController, f: { parent_id: "2" })
    assert_equal %w[Gamma], labels(c.send(:apply_filters, Category.all))
  end

  def test_invalid_undeclared_mode
    assert_raises(ArgumentError) { Class.new(FiltersController) { filterable undeclared: :warn } }
  end
end

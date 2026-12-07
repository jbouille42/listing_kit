# frozen_string_literal: true

require "test_helper"

class PaginationTest < Minitest::Test
  class PageController < ActionController::API
    include ListingKit::Pagination
  end

  class TotalController < PageController
    paginate total: true
  end

  def setup
    super
    45.times { |i| Category.create!(label: "c#{i}") }
  end

  def options(klass, params = {}) = ListingKit::PaginationOptions.new(klass, ActionController::Parameters.new(params))

  def page(klass, params = {}, rel = Category.order(:id))
    build_controller(klass, params).send(:paginate_records, rel)
  end

  def test_defaults_without_total
    recs, p = page(PageController)
    assert_equal [:offset, 1, 20, nil, nil, true],
                 [p.mode, p.page_number, p.page_size, p.total_count, p.page_count, p.has_next_page]
    assert_equal [false, false], [p.total_enabled, p.prev_enabled]
    assert_equal Category.order(:id).limit(20).ids, recs.map(&:id)
  end

  def test_with_total
    recs, p = page(TotalController)
    assert_equal [:offset, 1, 20, 45, 3, nil],
                 [p.mode, p.page_number, p.page_size, p.total_count, p.page_count, p.has_next_page]
    assert_equal [true, false], [p.total_enabled, p.prev_enabled]
    refute p.cursor?
    assert_equal Category.order(:id).limit(20).ids, recs.map(&:id)
  end

  def test_last_page_and_apply_pagination
    c = build_controller(PageController, page_number: "3")
    assert_equal Category.order(:id).offset(40).ids, c.send(:apply_pagination, Category.order(:id)).ids
    recs, = page(PageController, page_number: "3")
    assert_equal 5, recs.size
  end

  def test_clamping_and_garbage
    assert_equal [1, 100], page(PageController, page_number: "-3", page_size: "500").last.to_h.values_at(:page_number, :page_size)
    assert_equal 1,  page(PageController, page_size: "0").last.page_size
    assert_equal 20, page(PageController, page_size: "abc").last.page_size
    assert_equal 20, page(PageController, page_size: "").last.page_size
    assert_equal 1,  page(PageController, page_number: "abc").last.page_number
    assert_equal 1,  page(PageController, page_number: ["2"]).last.page_number
    assert_equal [2, 10], page(PageController, page_number: 2, page_size: 10).last.to_h.values_at(:page_number, :page_size)
  end

  def test_page_beyond_last_is_empty
    assert_empty page(PageController, page_number: "99").first
  end

  def test_huge_page_number_returns_empty_page
    assert_empty page(PageController, page_number: "99999999999999999999999").first
    assert_empty page(Class.new(PageController) { paginate total: false }, page_number: "99999999999999999999999").first
    c = build_controller(PageController, page_number: "99999999999999999999999")
    assert_empty c.send(:apply_pagination, Category.order(:id)).to_a
  end

  def test_empty_relation
    recs, p = page(TotalController, {}, Category.none)
    assert_empty recs
    assert_equal [0, 0], [p.total_count, p.page_count]
  end

  def test_count_ignores_order
    queries = capture_sql { assert_equal 45, page(TotalController, {}, Category.order(:label)).last.total_count }
    count_sql = queries.find { _1.include?("COUNT") }
    refute_includes count_sql, "ORDER BY"
  end

  def test_without_total_uses_has_next_page_and_no_count
    klass = Class.new(PageController) { paginate total: false }
    recs = p = nil
    queries = capture_sql { recs, p = page(klass, page_number: "2") }
    refute queries.any? { _1.include?("COUNT") }
    assert_equal [20, true, nil, nil, false], [recs.size, p.has_next_page, p.total_count, p.page_count, p.total_enabled]
    assert_equal [5, false], page(klass, page_number: "3").then { |r, pg| [r.size, pg.has_next_page] }
    ListingKit.config.pagination.offset.total = true
    assert_equal 45, page(PageController).last.total_count
  end

  def test_custom_param_names
    ListingKit.configure { |c| c.pagination.offset.page_number_param = :p; c.pagination.page_size_param = :per }
    p = page(PageController, p: "2", per: "10").last
    assert_equal [2, 10], [p.page_number, p.page_size]
  end

  def test_controller_and_global_settings_and_siblings
    big   = Class.new(PageController) { paginate page_size: 1000, max_page_size: 1000 }
    small = Class.new(PageController) { paginate page_size: 5, mode: :cursor }
    assert_equal 1000, page(big).last.page_size
    assert_equal 45, page(big).first.size
    assert_equal :cursor, options(small).mode
    assert_equal :offset, options(big).mode
    assert_equal 20, page(PageController).last.page_size
    ListingKit.config.pagination.page_size = 10
    assert_equal 10, page(PageController).last.page_size
    child = Class.new(big) { paginate page_size: 50 }
    assert_equal [50, 1000], [child.listing_page_size, child.listing_max_page_size]
    assert_equal [1000, 1000], [big.listing_page_size, big.listing_max_page_size]
  end

  def test_page_size_capped_by_effective_max
    klass = Class.new(PageController) { paginate page_size: 50 }
    assert_equal 50, page(klass).last.page_size
    ListingKit.config.pagination.max_page_size = 30
    assert_equal 30, page(klass).last.page_size
  end

  def test_total_defaults_depend_on_mode
    cursor = Class.new(PageController) { paginate mode: :cursor }
    assert_equal false, options(cursor).total?
    assert_equal false, options(PageController).total?
    assert_equal true,  options(Class.new(cursor) { paginate total: true }).total?
    ListingKit.config.pagination.offset.total = true
    assert_equal true,  options(PageController).total?
    ListingKit.config.pagination.cursor.total = true
    assert_equal true, options(cursor).total?
  end

  def test_prev_resolution
    assert_equal false, options(PageController).prev?
    assert_equal true, options(Class.new(PageController) { paginate prev: true }).prev?
    ListingKit.config.pagination.cursor.prev = true
    assert_equal true, options(PageController).prev?
  end

  def test_invalid_declarations
    assert_raises(ArgumentError) { Class.new(PageController) { paginate page_size: 0 } }
    assert_raises(ArgumentError) { Class.new(PageController) { paginate page_size: 50, max_page_size: 10 } }
    assert_raises(ArgumentError) { Class.new(Class.new(PageController) { paginate max_page_size: 10 }) { paginate page_size: 50 } }
    assert_raises(ArgumentError) { Class.new(PageController) { paginate mode: :keyset } }
    assert_raises(ArgumentError) { Class.new(PageController) { paginate total: "no" } }
  end
end

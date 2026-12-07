# frozen_string_literal: true

require "test_helper"

class CursorPaginationTest < Minitest::Test
  class CursorController < ActionController::API
    include ListingKit::Filtering
    include ListingKit::Sorting
    include ListingKit::Pagination
    sortable :id, :position, :created_at, :label # label is a lambda sort on the model
    paginate mode: :cursor, page_size: 4
  end

  BASE = Time.utc(2026, 1, 1)

  def setup
    super
    # Rows 3k and 3k+1 share created_at exactly; row 3k+2 is 1µs later (same millisecond).
    25.times do |i|
      Category.create!(label: "c#{i}", position: i % 5,
                       created_at: BASE + (i / 3).seconds + ((i % 3) / 2) * 0.000001)
    end
  end

  def run_page(klass, params = {})
    build_controller(klass, params).send(:paginate_records, Category.all)
  end

  # Follows next_cursor to the end, returns every id seen.
  def walk(klass, params = {})
    ids = []
    cursor = nil
    loop do
      recs, page = run_page(klass, params.merge(cursor: cursor).compact)
      ids.concat(recs.map(&:id))
      cursor = page.next_cursor
      return ids unless cursor
    end
  end

  def test_first_page_default_order_is_pk_asc
    recs, page = run_page(CursorController)
    assert_equal Category.order(:id).limit(4).ids, recs.map(&:id)
    assert_equal [:cursor, 4, nil, nil, nil], [page.mode, page.page_size, page.total_count, page.prev_cursor, page.page_number]
    assert_equal [false, false], [page.total_enabled, page.prev_enabled]
    assert page.cursor?
    refute_nil page.next_cursor
  end

  def test_walk_covers_every_row_once_with_ties_on_non_unique_column
    sorting = [{ name: "position", direction: "desc" }]
    assert_equal Category.order(position: :desc, id: :desc).ids, walk(CursorController, sorting: sorting)
  end

  def test_walk_on_datetime_with_sub_millisecond_ties
    assert_equal Category.order(:created_at, :id).ids, walk(CursorController, sorting: [{ name: "created_at" }])
    assert_equal Category.order(created_at: :desc, id: :desc).ids,
                 walk(CursorController, sorting: [{ name: "created_at", direction: "desc" }])
  end

  def test_multi_column_mixed_directions
    sorting = [{ name: "position" }, { name: "created_at", direction: "desc" }]
    assert_equal Category.order(:position, created_at: :desc, id: :desc).ids, walk(CursorController, sorting: sorting)
  end

  def test_last_page_has_no_next_cursor
    assert_equal 25, walk(CursorController).size
    assert_equal Category.order(:id).ids, walk(CursorController)
  end

  def test_ignores_existing_relation_order
    recs, = build_controller(CursorController).send(:paginate_records, Category.order(label: :desc))
    assert_equal Category.order(:id).limit(4).ids, recs.map(&:id)
  end

  def test_prev_cursor_returns_previous_page
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    assert_nil p1.prev_cursor
    assert p1.prev_enabled
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    back, p0 = run_page(klass, cursor: p2.prev_cursor)
    assert_equal Category.order(:id).limit(4).ids, back.map(&:id)
    assert_nil p0.prev_cursor
    assert_equal Category.order(:id).offset(4).limit(4).ids, run_page(klass, cursor: p0.next_cursor).first.map(&:id)
  end

  def test_prev_cursor_from_middle_page
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    _, p3 = run_page(klass, cursor: p2.next_cursor)
    back, pb = run_page(klass, cursor: p3.prev_cursor)
    assert_equal Category.order(:id).offset(4).limit(4).ids, back.map(&:id)
    refute_nil pb.prev_cursor
  end

  def test_empty_previous_page_falls_back_to_first_page
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    Category.where(id: Category.order(:id).limit(4).ids).delete_all # rows before page 2 are gone
    recs, back = run_page(klass, cursor: p2.prev_cursor)
    assert_equal Category.order(:id).limit(4).ids, recs.map(&:id)
    assert_nil back.prev_cursor
    refute_nil back.next_cursor
  end

  def test_fallback_counts_once_with_total
    klass = Class.new(CursorController) { paginate prev: true, total: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    Category.where(id: Category.order(:id).limit(4).ids).delete_all
    sqls = capture_sql { run_page(klass, cursor: p2.prev_cursor) }
    assert_equal 1, sqls.count { _1.include?("COUNT") }
  end

  def test_short_previous_page_falls_back_to_a_full_first_page
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    _, p3 = run_page(klass, cursor: p2.next_cursor)
    Category.where(id: Category.order(:id).limit(6).ids).delete_all # keeps 2 rows before page 3
    recs, back = run_page(klass, cursor: p3.prev_cursor)
    assert_equal Category.order(:id).limit(4).ids, recs.map(&:id)
    assert_nil back.prev_cursor
    refute_nil back.next_cursor
  end

  def test_regular_previous_page_runs_a_single_select
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    sqls = capture_sql { run_page(klass, cursor: p2.prev_cursor) }
    assert_equal 1, sqls.count { _1.include?("LIMIT") }
  end

  def test_empty_next_page_falls_back_to_the_last_page
    klass = Class.new(CursorController) { paginate prev: true }
    _, p1 = run_page(klass)
    _, p2 = run_page(klass, cursor: p1.next_cursor)
    Category.where(id: Category.order(:id).offset(8).ids).delete_all # everything after page 2
    recs, last = run_page(klass, cursor: p2.next_cursor)
    assert_equal Category.order(:id).last(4).map(&:id), recs.map(&:id)
    assert_nil last.next_cursor
    back, = run_page(klass, cursor: last.prev_cursor)
    assert_equal Category.order(:id).limit(4).ids, back.map(&:id)
  end

  def test_total_option
    klass = Class.new(CursorController) { paginate total: true }
    _, page = run_page(klass)
    assert_equal [25, true], [page.total_count, page.total_enabled]
    ListingKit.config.pagination.cursor.total = true
    assert_equal 25, run_page(CursorController).last.total_count
  end

  def test_scope_sort_rejected_even_as_default
    e = assert_raises(ListingKit::SortNotCursorableError) { run_page(CursorController, sorting: [{ name: "label" }]) }
    assert_equal "label", e.name
    ListingKit.config.sorting.default = { label: :asc }
    assert_raises(ListingKit::SortNotCursorableError) { run_page(CursorController) }
  end

  def test_tampered_or_mismatched_cursor
    _, page = run_page(CursorController)
    bad = [
      "%%%",
      Base64.urlsafe_encode64("not json"),
      Base64.urlsafe_encode64('{"d":"next","v":[1,2],"o":"id:asc:"}'),     # wrong number of values
      Base64.urlsafe_encode64('{"d":"sideways","v":[1],"o":"id:asc:"}'),   # unknown direction
      Base64.urlsafe_encode64('{"d":"next","v":[null],"o":"id:asc:"}'),    # null for a NOT NULL key
      Base64.urlsafe_encode64('{"d":"next","v":[1],"o":"id:desc:"}'),      # another sort
      Base64.urlsafe_encode64("[1]")
    ]
    bad.each do |token|
      assert_raises(ListingKit::InvalidCursorError, token) { run_page(CursorController, cursor: token) }
    end
    assert_raises(ListingKit::InvalidCursorError) { run_page(CursorController, cursor: ["x"]) }
    assert_raises(ListingKit::InvalidCursorError) do
      run_page(CursorController, cursor: page.next_cursor, sorting: [{ name: "position" }])
    end
  end

  def test_malformed_cursor_values_raise_invalid_cursor
    fp = "created_at:asc:,id:asc:" # the real fingerprint, so the values themselves are checked
    sorting = [{ name: "created_at" }]
    [[[1, 2], 1], [{ "a" => 1 }, 1], ["2026-01-01", "\xff".dup.force_encoding("BINARY")]].each do |values|
      token = Base64.urlsafe_encode64(JSON.generate({ "d" => "next", "v" => values, "o" => fp }), padding: false) rescue next
      assert_raises(ListingKit::InvalidCursorError, values.inspect) { run_page(CursorController, cursor: token, sorting: sorting) }
    end
    bad_utf8 = Base64.urlsafe_encode64(%({"d":"next","v":["\xff"],"o":"id:asc:"}).b.sub("\\xff", "\xff".b), padding: false)
    assert_raises(ListingKit::InvalidCursorError) { run_page(CursorController, cursor: bad_utf8) }
    nul = Base64.urlsafe_encode64(JSON.generate({ "d" => "next", "v" => ["a\u0000"], "o" => "id:asc:" }), padding: false)
    assert_raises(ListingKit::InvalidCursorError) { run_page(CursorController, cursor: nul) }
  end

  def test_duplicate_sort_name_keeps_first_direction
    sorting = [{ name: "position" }, { name: "position", direction: "desc" }]
    assert_equal Category.order(:position, :id).ids, walk(CursorController, sorting: sorting)
  end

  def test_blank_cursor_means_first_page
    assert_equal Category.order(:id).limit(4).ids, run_page(CursorController, cursor: "").first.map(&:id)
  end

  def test_cursor_token_round_trip
    token = ListingKit::Cursor.encode(direction: :prev, values: [1, "x"], fingerprint: "id:asc")
    cursor = ListingKit::Cursor.decode(token)
    assert_equal [:prev, [1, "x"], "id:asc"], [cursor.direction, cursor.values, cursor.fingerprint]
    refute_includes token, "="
  end

  def test_global_mode_without_sorting_module
    ListingKit.config.pagination.mode = :cursor
    plain = Class.new(ActionController::API) { include ListingKit::Pagination }
    recs, page = build_controller(plain).send(:paginate_records, Category.order(:label))
    assert_equal Category.order(:id).limit(20).ids, recs.map(&:id)
    refute_nil page.next_cursor
  end

  def test_apply_pagination_in_cursor_mode
    _, page = run_page(CursorController)
    rel = build_controller(CursorController, cursor: page.next_cursor).send(:apply_pagination, Category.all)
    assert_equal Category.order(:id).offset(4).limit(4).ids, rel.ids
  end

  def test_filters_combine_with_cursor
    klass = Class.new(CursorController) { filterable :position }
    ids = walk_filtered(klass, filters: { position: "2" })
    assert_equal Category.where(position: 2).order(:id).ids, ids
  end

  def test_custom_cursor_param
    ListingKit.config.pagination.cursor.param = :after
    _, page = run_page(CursorController)
    recs, = run_page(CursorController, after: page.next_cursor)
    assert_equal Category.order(:id).offset(4).limit(4).ids, recs.map(&:id)
  end

  private

  def walk_filtered(klass, params)
    ids = []
    cursor = nil
    loop do
      c = build_controller(klass, params.merge(cursor: cursor).compact)
      recs, page = c.send(:paginate_records, c.send(:apply_filters, Category.all))
      ids.concat(recs.map(&:id))
      cursor = page.next_cursor
      return ids unless cursor
    end
  end
end

# frozen_string_literal: true

require "test_helper"

class CursorExpressionTest < Minitest::Test
  class ProductsController < ActionController::API
    include ListingKit::Sorting
    include ListingKit::Pagination
    sortable :title, sql: "LOWER(products.title)"
    sortable :category, sql: "product_categories.label", joins: :category
    sortable :release, sql: "COALESCE(products.released_on, products.created_on)", type: :date
    sortable :published_at, nulls: :last
    sortable :published_first, sql: "products.published_at", type: :datetime, nulls: :first
    sortable :price
    paginate mode: :cursor, page_size: 3, prev: true
  end

  BASE = Time.utc(2026, 3, 1)

  def setup
    super
    Product.delete_all
    ProductCategory.delete_all
    cats = %w[alpha beta gamma].map { ProductCategory.create!(label: _1) }
    titles = %w[apple Apple banana APPLE cherry Banana date apple elder fig Fig grape]
    titles.each_with_index do |title, i|
      Product.create!(
        title: title, price: i % 4, category: cats[i % 3],
        released_on: i.even? ? Date.new(2026, 1, 1) + (i % 5) : nil,
        created_on: Date.new(2026, 1, 1) + (i % 3),
        # every third row has no publication date; others share instants 1µs apart
        published_at: (i % 3).zero? ? nil : BASE + (i / 4).seconds + (i % 2) * 0.000001
      )
    end
  end

  def page(params) = build_controller(ProductsController, params).send(:paginate_records, Product.all)

  # Walks forward to the end, then back to the start; returns [forward ids, backward ids].
  def walk(sorting)
    pages = []
    cursor = nil
    loop do
      recs, pg = page({ sorting: sorting, cursor: cursor }.compact)
      pages << [recs.map(&:id), pg]
      break unless (cursor = pg.next_cursor)
    end
    forward = pages.flat_map(&:first)

    backward = pages.last.first
    cursor = pages.last.last.prev_cursor
    while cursor
      recs, pg = page({ sorting: sorting, cursor: cursor })
      backward = recs.map(&:id) + backward
      cursor = pg.prev_cursor
    end
    [forward, backward]
  end

  # Expected ids: Ruby sort on [*keys, id], nils placed per `nulls`, each key with its direction.
  def expected(direction, nulls: nil, &key)
    products = Product.all.to_a
    with_value, without = products.partition { !key.call(_1).nil? }
    sorted = with_value.sort_by { [key.call(_1), _1.id] }
    sorted.reverse! if direction == :desc
    nil_rows = without.sort_by(&:id)
    nil_rows.reverse! if direction == :desc
    (nulls == :first ? nil_rows + sorted : sorted + nil_rows).map(&:id)
  end

  def assert_walk(expected_ids, sorting)
    forward, backward = walk(sorting)
    assert_equal expected_ids, forward, "forward #{sorting.inspect}"
    assert_equal expected_ids, backward, "backward #{sorting.inspect}"
  end

  def test_lower_expression_with_case_ties
    assert_walk expected(:asc) { _1.title.downcase }, [{ name: "title" }]
    assert_walk expected(:desc) { _1.title.downcase }, [{ name: "title", direction: "desc" }]
  end

  def test_joined_column
    assert_walk expected(:asc) { _1.category.label }, [{ name: "category" }]
    assert_walk expected(:desc) { _1.category.label }, [{ name: "category", direction: "desc" }]
  end

  def test_date_expression_read_from_select_alias
    assert_walk expected(:asc) { _1.released_on || _1.created_on }, [{ name: "release" }]
    assert_walk expected(:desc) { _1.released_on || _1.created_on }, [{ name: "release", direction: "desc" }]
  end

  def test_nulls_last_column_both_directions
    assert_walk expected(:asc, nulls: :last, &:published_at), [{ name: "published_at" }]
    assert_walk expected(:desc, nulls: :last, &:published_at), [{ name: "published_at", direction: "desc" }]
  end

  def test_nulls_first_expression_both_directions
    assert_walk expected(:asc, nulls: :first, &:published_at), [{ name: "published_first" }]
    assert_walk expected(:desc, nulls: :first, &:published_at), [{ name: "published_first", direction: "desc" }]
  end

  def test_nullable_first_criterion_then_other_column
    products = Product.all.to_a
    nulls, values = products.partition { _1.published_at.nil? }
    ordered = values.sort_by { [_1.published_at, -_1.price, -_1.id] } + nulls.sort_by { [-_1.price, -_1.id] }
    assert_walk ordered.map(&:id), [{ name: "published_at" }, { name: "price", direction: "desc" }]
  end

  def test_null_value_in_token
    sorting = [{ name: "published_first" }]
    null_ok = Base64.urlsafe_encode64(JSON.generate({ "d" => "next", "v" => [nil, 0], "o" => "published_first:asc:first,id:asc:" }), padding: false)
    recs, = page(sorting: sorting, cursor: null_ok)
    assert_equal expected(:asc, nulls: :first, &:published_at).first(3), recs.map(&:id)

    # NOT NULL column (the primary key): null is never valid.
    null_bad = Base64.urlsafe_encode64(JSON.generate({ "d" => "next", "v" => [nil], "o" => "id:asc:" }), padding: false)
    assert_raises(ListingKit::InvalidCursorError) { page(cursor: null_bad) }

    # Nullable column without nulls: — null follows the database's default placement.
    null_db_default = Base64.urlsafe_encode64(JSON.generate({ "d" => "next", "v" => [nil, 0], "o" => "price:asc:,id:asc:" }), padding: false)
    recs, = page(sorting: [{ name: "price" }], cursor: null_db_default)
    expected = Product.order(:price, :id).to_a
    nulls_first = !ActiveRecord::Base.connection.adapter_name.match?(/postg/i)
    # MySQL/SQLite: NULLs first, so every row follows. PostgreSQL: NULLs last, so
    # nothing follows and the empty page falls back to the last page.
    assert_equal (nulls_first ? expected.first(3) : expected.last(3)).map(&:id), recs.map(&:id)
  end

  def test_existing_select_is_kept
    recs, pg = build_controller(ProductsController, sorting: [{ name: "title" }])
               .send(:paginate_records, Product.select(:id, :title))
    assert_equal expected(:asc) { _1.title.downcase }.first(3), recs.map(&:id)
    assert recs.first.has_attribute?(:title)
    refute recs.first.has_attribute?(:price)
    nxt, = build_controller(ProductsController, sorting: [{ name: "title" }], cursor: pg.next_cursor)
           .send(:paginate_records, Product.select(:id, :title))
    assert_equal expected(:asc) { _1.title.downcase }[3, 3], nxt.map(&:id)
  end

  def test_total_counts_joined_relation
    klass = Class.new(ProductsController) { paginate total: true }
    _, pg = build_controller(klass, sorting: [{ name: "category" }]).send(:paginate_records, Product.all)
    assert_equal 12, pg.total_count
  end

  def test_lambda_sort_rejected_in_cursor_mode
    model = Class.new(Product) do
      extend ListingKit::Model
      listing_sort :cheap, ->(dir) { order(price: dir) }
    end
    klass = Class.new(ProductsController) { sortable :cheap }
    e = assert_raises(ListingKit::SortNotCursorableError) do
      build_controller(klass, sorting: [{ name: "cheap" }]).send(:paginate_records, model.all)
    end
    assert_equal "cheap", e.name
  end
end

# frozen_string_literal: true

require "test_helper"

class PaginationModulesTest < Minitest::Test
  def setup
    super
    5.times { |i| Category.create!(label: "c#{i}") }
  end

  # Concern dependencies are resolved on the host class, so check there.
  def test_composition
    host = Class.new(ActionController::API) { include ListingKit::Controller }
    [ListingKit::Pagination, ListingKit::OffsetPagination, ListingKit::CursorPagination,
     ListingKit::PaginationSettings, ListingKit::Filtering, ListingKit::Sorting].each do |mod|
      assert host.include?(mod), mod.name
    end
    offset_only = Class.new(ActionController::API) { include ListingKit::OffsetPagination }
    refute offset_only.include?(ListingKit::CursorPagination)
  end

  def test_offset_pagination_alone
    klass = Class.new(ActionController::API) do
      include ListingKit::OffsetPagination
      paginate page_size: 2, total: true
    end
    records, page = build_controller(klass, page_number: "2").send(:paginate_offset, Category.order(:id))
    assert_equal Category.order(:id).offset(2).limit(2).ids, records.map(&:id)
    assert_equal [:offset, 5, 3], [page.mode, page.total_count, page.page_count]
  end

  def test_cursor_pagination_alone
    klass = Class.new(ActionController::API) do
      include ListingKit::CursorPagination
      paginate page_size: 2
    end
    records, page = build_controller(klass).send(:paginate_cursor, Category.all)
    assert_equal Category.order(:id).limit(2).ids, records.map(&:id)
    nxt, = build_controller(klass, cursor: page.next_cursor).send(:paginate_cursor, Category.all)
    assert_equal Category.order(:id).offset(2).limit(2).ids, nxt.map(&:id)
  end
end

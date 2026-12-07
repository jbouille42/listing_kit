# frozen_string_literal: true

require "test_helper"

ActiveRecord::Schema.define do
  create_table :lines, primary_key: %i[shop_id line_no], force: true do |t|
    t.integer :shop_id
    t.integer :line_no
    t.string :label
  end
  create_table :views_rows, id: false, force: true do |t|
    t.string :label
  end
end

class Line < ActiveRecord::Base
  self.primary_key = %i[shop_id line_no] if ActiveRecord.version >= Gem::Version.new("7.1")
end

class ViewsRow < ActiveRecord::Base; end

class CompositeKeyTest < Minitest::Test
  class LinesController < ActionController::API
    include ListingKit::Pagination
    paginate mode: :cursor, page_size: 2
  end

  def setup
    super
    Line.delete_all
    [[2, 1], [1, 2], [1, 1], [2, 2], [1, 3]].each { |shop, id| Line.create!(shop_id: shop, line_no: id, label: "l#{shop}-#{id}") }
  end

  def test_walks_composite_primary_key
    skip "composite primary keys need Rails 7.1+" if ActiveRecord.version < Gem::Version.new("7.1")
    labels = []
    cursor = nil
    loop do
      recs, page = build_controller(LinesController, { cursor: cursor }.compact).send(:paginate_records, Line.all)
      labels.concat(recs.map(&:label))
      break unless (cursor = page.next_cursor)
    end
    assert_equal Line.order(:shop_id, :line_no).pluck(:label), labels
  end

  class SortedLinesController < ActionController::API
    include ListingKit::Sorting
    sortable :label
  end

  def test_offset_sort_uses_composite_primary_key
    skip "composite primary keys need Rails 7.1+" if ActiveRecord.version < Gem::Version.new("7.1")
    c = build_controller(SortedLinesController, sorting: [{ name: "label", direction: "desc" }])
    assert_equal "ORDER BY #{q("lines.label")} DESC, #{q("lines.shop_id")} DESC, #{q("lines.line_no")} DESC",
                 c.send(:apply_sorting, Line.all).to_sql[/ORDER BY.*/]
    assert_equal "ORDER BY #{q("lines.shop_id")} ASC, #{q("lines.line_no")} ASC",
                 build_controller(SortedLinesController).send(:apply_sorting, Line.all).to_sql[/ORDER BY.*/]
  end

  def test_sorting_without_primary_key_adds_nothing
    c = build_controller(SortedLinesController, sorting: [{ name: "label" }])
    assert_equal "ORDER BY #{q("views_rows.label")} ASC", c.send(:apply_sorting, ViewsRow.all).to_sql[/ORDER BY.*/]
    assert_nil build_controller(SortedLinesController).send(:apply_sorting, ViewsRow.all).to_sql[/ORDER BY.*/]
  end

  def test_model_without_primary_key_raises_clear_error
    error = assert_raises(ArgumentError) { build_controller(LinesController).send(:paginate_records, ViewsRow.all) }
    assert_match(/primary key/, error.message)
  end
end

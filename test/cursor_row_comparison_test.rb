# frozen_string_literal: true

require "test_helper"

ActiveRecord::Schema.define do
  create_table :scores, force: true do |t|
    t.integer :points, null: false
    t.integer :bonus
  end
end

class Score < ActiveRecord::Base; end

# Uniform directions on NOT NULL columns use a row comparison, which indexes
# serve directly; anything else keeps the expanded OR form.
class CursorRowComparisonTest < Minitest::Test
  class ScoresController < ActionController::API
    include ListingKit::Controller
    sortable :points, :bonus, :id
    paginate mode: :cursor, page_size: 3
  end

  def setup
    super
    Score.delete_all
    12.times { |i| Score.create!(points: i % 4, bonus: i % 3) }
  end

  def walk(sorting)
    ids = []
    sqls = []
    cursor = nil
    loop do
      result = nil
      sqls.concat(capture_sql do
        result = build_controller(ScoresController, { sorting: sorting, cursor: cursor }.compact)
                 .send(:listing_for, Score.all)
      end)
      ids.concat(result.records.map(&:id))
      break unless (cursor = result.next_cursor)
    end
    [ids, sqls.grep(/LIMIT/)]
  end

  def mysql? = ActiveRecord::Base.connection.adapter_name.match?(/mysql|trilogy/i)

  # MySQL does not turn row comparisons into index range scans: it keeps the OR form.
  def test_uniform_directions_use_row_comparison_except_on_mysql
    ids, sqls = walk([{ name: "points" }])
    assert_equal Score.order(:points, :id).ids, ids
    row = /\(#{Regexp.escape(q("scores.points"))}, #{Regexp.escape(q("scores.id"))}\) > \(/
    mysql? ? refute_match(row, sqls.last) : assert_match(row, sqls.last)

    ids, sqls = walk([{ name: "points", direction: "desc" }])
    assert_equal Score.order(points: :desc, id: :desc).ids, ids
    mysql? ? refute_match(/\) < \(/, sqls.last) : assert_match(/\) < \(/, sqls.last)
  end

  ROW = ->(test) { /\(#{Regexp.escape(test.q("scores.points"))}, #{Regexp.escape(test.q("scores.id"))}\) [<>] \(/ }

  def test_row_comparison_forced_on_every_database
    ListingKit.config.pagination.cursor.row_comparison = true
    ids, sqls = walk([{ name: "points" }])
    assert_equal Score.order(:points, :id).ids, ids
    assert_match ROW.call(self), sqls.last

    ids, sqls = walk([{ name: "points", direction: "desc" }])
    assert_equal Score.order(points: :desc, id: :desc).ids, ids
    assert_match ROW.call(self), sqls.last
  end

  def test_row_comparison_disabled_on_every_database
    ListingKit.config.pagination.cursor.row_comparison = false
    ids, sqls = walk([{ name: "points" }])
    assert_equal Score.order(:points, :id).ids, ids
    refute_match ROW.call(self), sqls.last
  end

  def test_row_comparison_setting_is_validated
    assert_raises(ArgumentError) { ListingKit.config.pagination.cursor.row_comparison = :sometimes }
  end

  def test_mixed_directions_keep_or_form
    sorting = [{ name: "points" }, { name: "id", direction: "desc" }]
    ids, sqls = walk(sorting)
    assert_equal Score.order(:points, id: :desc).ids, ids
    refute_match(/\) > \(/, sqls.last)
  end

  def test_nullable_column_keeps_or_form
    ids, sqls = walk([{ name: "bonus" }])
    assert_equal Score.order(:bonus, :id).ids, ids
    refute_match(/\) > \(/, sqls.last)
  end
end

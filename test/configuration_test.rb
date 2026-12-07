# frozen_string_literal: true

require "test_helper"

class ConfigurationTest < Minitest::Test
  def config = ListingKit.config

  def test_defaults
    assert_equal [:filters, :raise], [config.filtering.param, config.filtering.undeclared]
    assert_equal [:sorting, nil, :raise], [config.sorting.param, config.sorting.default, config.sorting.undeclared]
    p = config.pagination
    assert_equal [:offset, 20, 100, :page_size], [p.mode, p.page_size, p.max_page_size, p.page_size_param]
    assert_equal [false, :page_number], [p.offset.total, p.offset.page_number_param]
    assert_equal [false, false, :cursor, false, :sha256, :auto],
                 [p.cursor.total, p.cursor.prev, p.cursor.param, p.cursor.encrypt, p.cursor.digest, p.cursor.row_comparison]
    assert_equal ListingKit::DefaultSerializer, config.serializer
  end

  def test_block_style
    ListingKit.configure do |c|
      c.filtering { |f| f.undeclared = :ignore }
      c.sorting { |s| s.default = { "id" => "DESC" } }
      c.pagination do |p|
        p.mode = :cursor
        p.page_size = 500
        p.max_page_size = 1000
        p.offset { |o| o.total = true }
        p.cursor { |cur| cur.prev = true }
      end
    end
    assert_equal :ignore, config.filtering.undeclared
    assert_equal({ id: :desc }, config.sorting.default)
    assert_equal [:cursor, 500, 1000, true, true],
                 [config.pagination.mode, config.pagination.page_size, config.pagination.max_page_size,
                  config.pagination.offset.total, config.pagination.cursor.prev]
  end

  def test_direct_assignment
    config.pagination.cursor.prev = true
    config.sorting.default = false
    assert_equal [true, false], [config.pagination.cursor.prev, config.sorting.default]
  end

  def test_configure_rejects_page_size_above_max
    assert_raises(ArgumentError) { ListingKit.configure { |c| c.pagination.page_size = 200 } }
  end

  def test_rejects_invalid_values
    assert_raises(ArgumentError) { config.filtering.undeclared = :warn }
    assert_raises(ArgumentError) { config.sorting.undeclared = :warn }
    assert_raises(ArgumentError) { config.pagination.page_size = 0 }
    assert_raises(ArgumentError) { config.pagination.max_page_size = "10" }
    assert_raises(ArgumentError) { config.sorting.default = { id: :up } }
    assert_raises(ArgumentError) { config.pagination.mode = :keyset }
    assert_raises(ArgumentError) { config.pagination.cursor.total = "yes" }
    assert_raises(ArgumentError) { config.serializer = Object.new }
    assert_raises(ArgumentError) { config.filtering.param = 1 }
  end

  def test_params_and_modes_are_symbolized
    config.filtering.param = "f"
    config.filtering.undeclared = "ignore"
    assert_equal [:f, :ignore], [config.filtering.param, config.filtering.undeclared]
  end

  def test_reset_config
    config.pagination.page_size = 5
    ListingKit.reset_config!
    assert_equal 20, config.pagination.page_size
  end

  def test_error_messages_and_name
    e = ListingKit::SortNotAllowedError.new("foo")
    assert_kind_of ListingKit::Error, e
    assert_equal "foo", e.name
    assert_equal "`foo` sorting not in authorized list", e.message
    assert_equal "`foo` filter not exists", ListingKit::FilterNotExistsError.new("foo").message
    assert_equal "`foo` filter not in authorized list", ListingKit::FilterNotAllowedError.new("foo").message
    assert_equal "`foo` sorting not exists", ListingKit::SortNotExistsError.new("foo").message
    assert_equal "`foo` sorting not available with cursor pagination",
                 ListingKit::SortNotCursorableError.new("foo").message
    assert_equal "invalid cursor", ListingKit::InvalidCursorError.new.message
  end
end

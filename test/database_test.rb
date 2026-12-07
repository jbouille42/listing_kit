# frozen_string_literal: true

require "test_helper"

class DatabaseTest < Minitest::Test
  ADAPTERS = { "sqlite" => "sqlite", "postgresql" => "postgresql", "mysql" => "trilogy" }.freeze

  def test_runs_on_the_requested_database
    expected = ADAPTERS.fetch(ENV.fetch("DB", "sqlite"))
    assert_includes ActiveRecord::Base.connection.adapter_name.downcase, expected
  end
end

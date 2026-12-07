# frozen_string_literal: true

require "test_helper"

# What including the gem adds to an application's controllers: nothing public,
# a short list of documented protected methods, no private helpers that could
# clash with the application's own methods.
class FootprintTest < Minitest::Test
  BASE = ActionController::API

  def added_methods(host, kind)
    host.public_send(kind) - BASE.public_send(kind)
  end

  def host = Class.new(BASE) { include ListingKit::Controller }

  def test_no_public_instance_methods
    assert_empty added_methods(host, :public_instance_methods)
    assert_empty host.action_methods.to_a
  end

  def test_protected_instance_methods_are_the_documented_ones
    expected = %i[
      listing_for apply_filters apply_sorting sort_terms apply_pagination paginate_records
      apply_offset_pagination paginate_offset apply_cursor_pagination paginate_cursor
    ]
    assert_equal expected.sort, added_methods(host, :protected_instance_methods).sort
  end

  def test_no_private_instance_methods
    assert_empty added_methods(host, :private_instance_methods)
  end

  def test_class_methods_are_the_dsl_and_prefixed_settings
    added = host.singleton_methods - BASE.singleton_methods
    dsl = %i[filterable sortable paginate listing_serializer]
    assert_empty added - dsl - added.grep(/\Alisting_/)
    refute(added.any? { _1.end_with?("?") })
  end
end

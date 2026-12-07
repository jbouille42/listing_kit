# frozen_string_literal: true

module ListingKit
  # Page metadata for both modes; fields that do not apply are nil.
  # total_enabled / prev_enabled tell serializers which keys make sense.
  Page = Data.define(
    :mode, :page_size, :page_number, :total_count, :page_count, :has_next_page,
    :next_cursor, :prev_cursor, :total_enabled, :prev_enabled
  ) do
    def initialize(mode:, page_size:, total_enabled:, prev_enabled:, page_number: nil, total_count: nil,
                   page_count: nil, has_next_page: nil, next_cursor: nil, prev_cursor: nil)
      super
    end

    def cursor? = mode == :cursor
  end
end

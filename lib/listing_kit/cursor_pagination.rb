# frozen_string_literal: true

module ListingKit
  # Orders the relation itself from the sort terms (primary key ascending when
  # Sorting is not included).
  module CursorPagination
    extend ActiveSupport::Concern
    include PaginationSettings

    protected

    def apply_cursor_pagination(relation)
      ListingKit.cursor_paginator(self, relation).apply
    end

    # => [Array of records, ListingKit::Page]
    def paginate_cursor(relation)
      ListingKit.cursor_paginator(self, relation).call
    end
  end
end

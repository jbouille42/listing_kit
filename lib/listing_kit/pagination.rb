# frozen_string_literal: true

module ListingKit
  # Both pagination modes; `paginate mode:` (or config.pagination) picks one per request.
  module Pagination
    extend ActiveSupport::Concern
    include OffsetPagination
    include CursorPagination

    protected

    def apply_pagination(relation)
      ListingKit.paginator(self, relation).apply
    end

    # => [Array of records, ListingKit::Page]
    def paginate_records(relation)
      ListingKit.paginator(self, relation).call
    end
  end
end

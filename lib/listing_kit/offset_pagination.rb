# frozen_string_literal: true

module ListingKit
  module OffsetPagination
    extend ActiveSupport::Concern
    include PaginationSettings

    protected

    def apply_offset_pagination(relation)
      ListingKit.offset_paginator(self, relation).apply
    end

    # => [Array of records, ListingKit::Page]
    def paginate_offset(relation)
      ListingKit.offset_paginator(self, relation).call
    end
  end
end

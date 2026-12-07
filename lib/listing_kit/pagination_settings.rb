# frozen_string_literal: true

module ListingKit
  # The `paginate` DSL shared by offset and cursor pagination.
  module PaginationSettings
    extend ActiveSupport::Concern

    included do
      # nil everywhere means "follow ListingKit.config".
      class_attribute :listing_page_size, :listing_max_page_size, :listing_pagination_mode,
                      :listing_total, :listing_cursor_prev,
                      instance_accessor: false, instance_predicate: false, default: nil
    end

    class_methods do
      def paginate(page_size: nil, max_page_size: nil, mode: nil, total: nil, prev: nil)
        page_size = Validation.positive_integer!(:page_size, page_size) unless page_size.nil?
        max_page_size = Validation.positive_integer!(:max_page_size, max_page_size) unless max_page_size.nil?
        effective_page_size = page_size || listing_page_size
        effective_max = max_page_size || listing_max_page_size
        if effective_page_size && effective_max && effective_page_size > effective_max
          raise ArgumentError, "page_size (#{effective_page_size}) must be <= max_page_size (#{effective_max})"
        end

        self.listing_page_size = page_size unless page_size.nil?
        self.listing_max_page_size = max_page_size unless max_page_size.nil?
        self.listing_pagination_mode = Validation.pagination_mode!(mode) unless mode.nil?
        self.listing_total = Validation.boolean!(:total, total) unless total.nil?
        self.listing_cursor_prev = Validation.boolean!(:prev, prev) unless prev.nil?
      end
    end
  end
end

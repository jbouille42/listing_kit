# frozen_string_literal: true

module ListingKit
  # Effective pagination settings for one request: controller settings, else
  # ListingKit.config, applied to the request params.
  class PaginationOptions
    # Capped so the OFFSET stays within a 64-bit integer; such a page is simply empty.
    MAX_OFFSET = 2**62

    def initialize(controller_class, params)
      @controller_class = controller_class
      @params = params
    end

    def mode
      @controller_class.listing_pagination_mode || config.mode
    end

    def total?
      total = @controller_class.listing_total
      return total unless total.nil?

      mode == :cursor ? config.cursor.total : config.offset.total
    end

    def prev?
      prev = @controller_class.listing_cursor_prev
      prev.nil? ? config.cursor.prev : prev
    end

    def page_size
      @page_size ||= compute_page_size
    end

    def page_number
      @page_number ||= (integer_param(config.offset.page_number_param) || 1).clamp(1, MAX_OFFSET / page_size + 1)
    end

    def cursor
      @params[config.cursor.param]
    end

    private

    def compute_page_size
      max = @controller_class.listing_max_page_size || config.max_page_size
      default = [@controller_class.listing_page_size || config.page_size, max].min
      (integer_param(config.page_size_param) || default).clamp(1, max)
    end

    def config = ListingKit.config.pagination

    def integer_param(name)
      value = @params[name]
      return value if value.is_a?(Integer)

      Integer(value, 10, exception: false) if value.is_a?(String)
    end
  end
end

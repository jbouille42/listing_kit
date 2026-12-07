# frozen_string_literal: true

module ListingKit
  # Default response format; only emits the keys that make sense for the mode and options.
  module DefaultSerializer
    def self.call(result)
      result.cursor? ? cursor(result) : offset(result)
    end

    def self.offset(result)
      hash = { page_number: result.page_number, page_size: result.page_size }
      if result.page.total_enabled
        hash.merge!(page_count: result.page_count, total_count: result.total_count)
      else
        hash[:has_next_page] = result.has_next_page
      end
      hash.merge(list: result.records)
    end

    def self.cursor(result)
      hash = { page_size: result.page_size, next_cursor: result.next_cursor }
      hash[:prev_cursor] = result.prev_cursor if result.page.prev_enabled
      hash[:total_count] = result.total_count if result.page.total_enabled
      hash.merge(list: result.records)
    end

    private_class_method :offset, :cursor
  end
end

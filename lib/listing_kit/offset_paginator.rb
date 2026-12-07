# frozen_string_literal: true

module ListingKit
  # page_number / page_size pagination, with an optional COUNT.
  class OffsetPaginator
    def initialize(relation:, page_number:, page_size:, total:)
      @relation = relation
      @page_number = page_number
      @page_size = page_size
      @total = total
    end

    def apply
      @relation.offset(offset).limit(@page_size)
    end

    # => [Array of records, ListingKit::Page]
    def call
      @total ? page_with_total : page_without_total
    end

    private

    def offset = (@page_number - 1) * @page_size

    def page_with_total
      total = @relation.unscope(:order).count(:all)
      page = Page.new(mode: :offset, page_number: @page_number, page_size: @page_size, total_count: total,
                      page_count: (total.to_f / @page_size).ceil, total_enabled: true, prev_enabled: false)
      [apply.to_a, page]
    end

    # No COUNT: one extra row tells whether a next page exists.
    def page_without_total
      records = @relation.offset(offset).limit(@page_size + 1).to_a
      page = Page.new(mode: :offset, page_number: @page_number, page_size: @page_size,
                      has_next_page: records.size > @page_size, total_enabled: false, prev_enabled: false)
      [records.first(@page_size), page]
    end
  end
end

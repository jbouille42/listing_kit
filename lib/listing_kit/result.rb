# frozen_string_literal: true

module ListingKit
  # The page of records plus its metadata. It behaves as a collection of the
  # page's records (each, map, size, to_a…), so record serializers take it as
  # is; `wrap` then puts their output in the envelope, and `render json:` on
  # the result itself renders the envelope with the records.
  class Result
    include Enumerable

    attr_reader :records, :page

    delegate :page_number, :page_size, :page_count, :total_count, :has_next_page,
             :next_cursor, :prev_cursor, :cursor?, to: :page
    delegate :size, :length, :empty?, :last, :[], to: :records

    def initialize(records:, page:, serializer:)
      @records = records
      @page = page
      @serializer = serializer
    end

    def each(&)
      return enum_for(:each) { size } unless block_given?

      records.each(&)
      self
    end

    def to_a = records.to_a
    alias to_ary to_a

    # The envelope with `list` (or whatever the envelope serializer names it)
    # holding the given serialized records.
    def wrap(serialized)
      @serializer.call(with_records(serialized))
    end

    def to_h
      @serializer.call(self)
    end

    # Options (only:, include:…) apply to the records, not to the envelope.
    def as_json(options = nil)
      return to_h.as_json if options.blank?

      wrap(records.as_json(options)).as_json
    end

    private

    def with_records(list)
      self.class.new(records: list, page: page, serializer: @serializer)
    end
  end
end

# frozen_string_literal: true

module ListingKit
  # A developer mistake (missing secret…), not a bad request: not a ListingKit::Error.
  class ConfigurationError < ArgumentError; end

  class Error < StandardError
    attr_reader :name

    def initialize(name = nil)
      @name = name
      super(build_message)
    end

    private

    # :nocov:
    def build_message
      raise NotImplementedError
    end
    # :nocov:
  end

  class FilterNotAllowedError < Error
    private def build_message = "`#{name}` filter not in authorized list"
  end

  class FilterNotExistsError < Error
    private def build_message = "`#{name}` filter not exists"
  end

  class SortNotAllowedError < Error
    private def build_message = "`#{name}` sorting not in authorized list"
  end

  class SortNotExistsError < Error
    private def build_message = "`#{name}` sorting not exists"
  end

  class SortNotCursorableError < Error
    private def build_message = "`#{name}` sorting not available with cursor pagination"
  end

  class InvalidFilterValueError < Error
    private def build_message = "`#{name}` filter value is invalid"
  end

  class InvalidCursorError < Error
    private def build_message = "invalid cursor"
  end
end

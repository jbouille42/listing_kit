# frozen_string_literal: true

module ListingKit
  # Argument checks shared by the configuration and the controller DSL.
  module Validation
    UNDECLARED_MODES = %i[raise ignore].freeze
    PAGINATION_MODES = %i[offset cursor].freeze
    DIRECTIONS = %i[asc desc].freeze

    module_function

    def positive_integer!(name, value)
      return value if value.is_a?(Integer) && value >= 1

      raise ArgumentError, "#{name} must be an Integer >= 1, got #{value.inspect}"
    end

    def undeclared_mode!(value)
      symbol!(:undeclared, value, UNDECLARED_MODES)
    end

    def pagination_mode!(value)
      symbol!(:pagination, value, PAGINATION_MODES)
    end

    def boolean!(name, value)
      return value if value == true || value == false

      raise ArgumentError, "#{name} must be true or false, got #{value.inspect}"
    end

    def sort_hash!(hash)
      raise ArgumentError, "sort must be a Hash, got #{hash.inspect}" unless hash.is_a?(Hash)

      hash.to_h do |column, direction|
        [column.to_sym, symbol!(:direction, direction.to_s.downcase, DIRECTIONS)]
      end
    end

    def serializer!(value)
      return value if value.respond_to?(:call)

      raise ArgumentError, "serializer must respond to #call, got #{value.inspect}"
    end

    def symbol!(name, value, allowed)
      symbol = value.to_sym if value.is_a?(String) || value.is_a?(Symbol)
      return symbol if allowed.include?(symbol)

      raise ArgumentError, "#{name} must be one of #{allowed.inspect}, got #{value.inspect}"
    end
  end

  # Small helpers for the configuration sections.
  module ConfigSection
    def self.included(base) = base.extend(ClassMethods)

    module ClassMethods
      def symbol_setting(*names)
        names.each do |name|
          define_method(:"#{name}=") do |value|
            raise ArgumentError, "#{name} must be a String or Symbol" unless value.is_a?(String) || value.is_a?(Symbol)

            instance_variable_set(:"@#{name}", value.to_sym)
          end
        end
      end

      def boolean_setting(*names)
        names.each do |name|
          define_method(:"#{name}=") { |value| instance_variable_set(:"@#{name}", Validation.boolean!(name, value)) }
        end
      end

      def undeclared_setting
        define_method(:undeclared=) { |value| @undeclared = Validation.undeclared_mode!(value) }
      end
    end

    private

    def section(ivar)
      value = instance_variable_get(ivar)
      yield value if block_given?
      value
    end
  end

  class Configuration
    include ConfigSection

    class Filtering
      include ConfigSection
      attr_reader :param, :undeclared
      symbol_setting :param
      undeclared_setting

      def initialize
        @param = :filters
        @undeclared = :raise
      end
    end

    class Sorting
      include ConfigSection
      attr_reader :param, :undeclared, :default
      symbol_setting :param
      undeclared_setting

      def initialize
        @param = :sorting
        @undeclared = :raise
        @default = nil
      end

      # nil: primary key ascending; false: no default sort; Hash: that sort.
      def default=(value)
        @default = value.nil? || value == false ? value : Validation.sort_hash!(value)
      end
    end

    class Offset
      include ConfigSection
      attr_reader :total, :page_number_param
      boolean_setting :total
      symbol_setting :page_number_param

      def initialize
        @total = false
        @page_number_param = :page_number
      end
    end

    class Cursor
      include ConfigSection
      DIGESTS = %i[sha256 sha384 sha512].freeze

      ROW_COMPARISON = [:auto, true, false].freeze

      attr_reader :total, :prev, :param, :encrypt, :digest, :row_comparison
      boolean_setting :total, :prev, :encrypt
      symbol_setting :param

      def initialize
        @total = false
        @prev = false
        @param = :cursor
        @secret = nil
        @encrypt = false # true: tokens encrypted (unreadable), not only signed
        @digest = :sha256 # HMAC digest for signatures and key derivation
        # Keyset pages as (a, b) > (x, y) when applicable: :auto (PostgreSQL and
        # SQLite, not MySQL, which does not index-scan it), true or false.
        @row_comparison = :auto
      end

      def row_comparison=(value)
        unless ROW_COMPARISON.include?(value)
          raise ArgumentError, "row_comparison must be :auto, true or false, got #{value.inspect}"
        end

        @row_comparison = value
      end

      def digest=(value)
        @digest = Validation.symbol!(:digest, value, DIGESTS)
      end

      # Secret used to sign cursor tokens; defaults to the Rails application's
      # secret_key_base. Without any secret, tokens are not signed.
      def secret
        @secret || rails_secret
      end

      def secret=(value)
        raise ArgumentError, "secret must be a non-empty String or nil" unless value.nil? || (value.is_a?(String) && !value.empty?)

        @secret = value
      end

      private

      def rails_secret
        return unless defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application

        ::Rails.application.secret_key_base
      rescue StandardError
        nil
      end
    end

    class Pagination
      include ConfigSection
      attr_reader :mode, :page_size, :max_page_size, :page_size_param
      symbol_setting :page_size_param

      def initialize
        @mode = :offset
        @page_size = 20
        @max_page_size = 100
        @page_size_param = :page_size
        @offset = Offset.new
        @cursor = Cursor.new
      end

      def offset(&) = section(:@offset, &)
      def cursor(&) = section(:@cursor, &)

      def mode=(value)
        @mode = Validation.pagination_mode!(value)
      end

      def page_size=(value)
        @page_size = Validation.positive_integer!(:page_size, value)
      end

      def max_page_size=(value)
        @max_page_size = Validation.positive_integer!(:max_page_size, value)
      end
    end

    attr_reader :serializer

    def initialize
      @filtering = Filtering.new
      @sorting = Sorting.new
      @pagination = Pagination.new
      @serializer = DefaultSerializer
    end

    def filtering(&) = section(:@filtering, &)
    def sorting(&) = section(:@sorting, &)
    def pagination(&) = section(:@pagination, &)

    def serializer=(value)
      @serializer = Validation.serializer!(value)
    end

    def validate!
      if pagination.page_size > pagination.max_page_size
        raise ArgumentError,
              "page_size (#{pagination.page_size}) must be <= max_page_size (#{pagination.max_page_size})"
      end

      self
    end
  end
end

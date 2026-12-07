# frozen_string_literal: true

module ListingKit
  # Casts request values for sql: filters with the declared type, rejecting
  # values the type would silently coerce ("abc" → 0 for an integer, "garbage"
  # → true for a boolean) and numbers too large to be meaningful.
  module FilterValue
    INTEGER = /\A\s*[+-]?\d{1,40}\s*\z/
    NUMBER = /\A\s*[+-]?(\d{1,40}(\.\d{0,40})?|\.\d{1,40})([eE][+-]?\d{1,3})?\s*\z/
    BOOLEAN = %w[true false t f 1 0 yes no on off].freeze

    module_function

    def cast!(name, type, raw)
      return nil if raw.nil?

      raise InvalidFilterValueError, name unless well_formed?(type, raw)

      value = type.cast(raw.is_a?(String) || numeric?(type) ? raw : raw.to_s)
      raise InvalidFilterValueError, name if value.nil? || (value.respond_to?(:finite?) && !value.finite?)

      type.serialize(value)
    rescue ArgumentError, TypeError, ActiveModel::RangeError, ActiveRecord::RangeError
      raise InvalidFilterValueError, name
    end

    def well_formed?(type, raw)
      return !(raw.is_a?(Float) && !raw.finite?) unless raw.is_a?(String)
      return raw.match?(INTEGER) if type.is_a?(ActiveModel::Type::Integer)
      return raw.match?(NUMBER) if numeric?(type)
      return BOOLEAN.include?(raw.strip.downcase) if type.is_a?(ActiveModel::Type::Boolean)

      true
    end

    def numeric?(type)
      type.is_a?(ActiveModel::Type::Integer) || type.is_a?(ActiveModel::Type::Float) ||
        type.is_a?(ActiveModel::Type::Decimal)
    end
  end
end

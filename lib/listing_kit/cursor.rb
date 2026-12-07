# frozen_string_literal: true

require "json"
require "openssl"

module ListingKit
  # Opaque keyset cursor: URL-safe Base64 of
  # {"d": "next"|"prev", "v": [values], "o": fingerprint, "k": [kinds]},
  # followed by ".<signature>" when a secret is configured (HMAC-SHA256), so a
  # client cannot forge or alter a token. With encrypt: true the JSON is
  # encrypted with AES-256-GCM instead (unreadable and tamper-proof). The HMAC
  # digest (SHA-256 by default, SHA-384 or SHA-512) is configurable.
  # "k" (optional) tags values of untyped expressions read as dates, times or
  # decimals so they are cast back to the same kind.
  Cursor = Data.define(:direction, :values, :fingerprint, :kinds) do
    def initialize(direction:, values:, fingerprint:, kinds: nil)
      super
    end

    def self.encode(direction:, values:, fingerprint:, kinds: nil, secret: nil, encrypt: false, digest: :sha256)
      data = { "d" => direction.to_s, "v" => values, "o" => fingerprint }
      data["k"] = kinds if kinds&.any?
      json = JSON.generate(data)
      return encrypt(json, secret!(secret), digest) if encrypt

      payload = base64url_encode(json)
      secret ? "#{payload}.#{signature(payload, secret, digest)}" : payload
    end

    def self.decode(token, secret: nil, encrypt: false, digest: :sha256)
      data = JSON.parse(encrypt ? decrypt(token, secret!(secret), digest) : verified_json(token, secret, digest))
      raise InvalidCursorError unless data.is_a?(Hash) && %w[next prev].include?(data["d"]) &&
                                      data["v"].is_a?(Array) && data["o"].is_a?(String)

      kinds = data["k"]
      unless kinds.nil? || (kinds.is_a?(Array) && kinds.size == data["v"].size &&
                            kinds.all? { |k| k.nil? || Cursor::KINDS.include?(k) })
        raise InvalidCursorError
      end

      new(direction: data["d"].to_sym, values: data["v"], fingerprint: data["o"], kinds: kinds)
    rescue ArgumentError, JSON::ParserError, OpenSSL::Cipher::CipherError
      raise InvalidCursorError
    end

    def self.verified_json(token, secret, digest)
      payload, signature = token.split(".", 2)
      if secret
        raise InvalidCursorError unless signature && secure_compare(signature, signature(payload, secret, digest))
      elsif signature
        raise InvalidCursorError
      end
      base64url_decode(payload)
    end

    def self.secret!(secret)
      return secret if secret

      raise ListingKit::ConfigurationError,
            "cursor encryption needs a secret (config.pagination.cursor.secret or Rails' secret_key_base)"
    end

    # AES-256-GCM: random 12-byte IV, 16-byte authentication tag.
    def self.encrypt(json, secret, digest)
      cipher = OpenSSL::Cipher.new("aes-256-gcm").encrypt
      cipher.key = derived_key(secret, "listing_kit/cursor/encrypt", digest).byteslice(0, 32)
      iv = cipher.random_iv
      cipher.auth_data = ""
      ciphertext = cipher.update(json) + cipher.final
      base64url_encode(iv + cipher.auth_tag + ciphertext)
    end

    def self.decrypt(token, secret, digest)
      raw = base64url_decode(token)
      raise InvalidCursorError if raw.bytesize < 29

      cipher = OpenSSL::Cipher.new("aes-256-gcm").decrypt
      cipher.key = derived_key(secret, "listing_kit/cursor/encrypt", digest).byteslice(0, 32)
      cipher.iv = raw.byteslice(0, 12)
      cipher.auth_tag = raw.byteslice(12, 16)
      cipher.auth_data = ""
      cipher.update(raw.byteslice(28..)) + cipher.final
    end

    def self.derived_key(secret, purpose, digest) = OpenSSL::HMAC.digest(digest.to_s.upcase, secret, purpose)

    # URL-safe Base64 without padding, with core Ruby only (the base64 library
    # is no longer a default gem since Ruby 3.4).
    def self.base64url_encode(string)
      [string].pack("m0").tr("+/", "-_").delete("=")
    end

    def self.base64url_decode(token)
      raise ArgumentError, "invalid base64" unless token.is_a?(String) && token.match?(/\A[A-Za-z0-9_-]*\z/)

      (token.tr("-_", "+/") + ("=" * (-token.size % 4))).unpack1("m0")
    end

    # A key derived for this purpose, so the application secret is never used
    # directly; the signature keeps the first half of the HMAC (16, 24 or 32
    # bytes for SHA-256, -384, -512).
    def self.signature(payload, secret, digest)
      key = derived_key(secret, "listing_kit/cursor", digest)
      mac = OpenSSL::HMAC.digest(digest.to_s.upcase, key, payload)
      base64url_encode(mac.byteslice(0, mac.bytesize / 2))
    end

    def self.secure_compare(a, b)
      a.bytesize == b.bytesize && OpenSSL.fixed_length_secure_compare(a, b)
    end
  end

  Cursor::KINDS = %w[datetime date decimal].freeze
end

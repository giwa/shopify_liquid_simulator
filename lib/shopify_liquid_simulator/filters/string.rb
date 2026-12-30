# frozen_string_literal: true

require 'cgi'
require 'digest'
require 'json'
require 'openssl'

module ShopifyLiquidSimulator
  module Filters
    module StringFilters
      # What Ruby's own URI escaping (RFC 2396) treats as unsafe in a whole URL.
      URL_UNSAFE = %r{[^\-_.!~*'()a-zA-Z\d;/?:@&=+$,\[\]]}

      # Slashes and HTML-significant characters are escaped, so the output is safe inside <script>.
      def json(input)
        JSON.generate(input).gsub('/', '\/').gsub('&', '\u0026').gsub('<', '\u003c').gsub('>', '\u003e')
      end

      def md5(input) = Digest::MD5.hexdigest(input.to_s)
      def sha1(input) = Digest::SHA1.hexdigest(input.to_s)
      def sha256(input) = Digest::SHA256.hexdigest(input.to_s)
      def hmac_sha1(input, secret) = OpenSSL::HMAC.hexdigest('SHA1', secret.to_s, input.to_s)
      def hmac_sha256(input, secret) = OpenSSL::HMAC.hexdigest('SHA256', secret.to_s, input.to_s)

      def camelize(input)
        input.to_s.split(/[^\p{L}\p{M}\p{N}]+/).map { |word| word.sub(/\A[a-z]/, &:upcase) }.join
      end

      # https://shopify.dev/docs/api/liquid/basics#modifying-handles
      # The reference only describes ASCII. Letters of other scripts are kept.
      def handleize(input)
        input.to_s.downcase.gsub(/[^\p{L}\p{M}\p{N}]+/, '-').gsub(/\A-|-\z/, '')
      end
      alias handle handleize

      def url_escape(input)
        percent_encode(input, URL_UNSAFE)
      end

      # The same characters as url_escape, plus &.
      def url_param_escape(input)
        percent_encode(input, URL_UNSAFE).gsub('&', '%26')
      end

      def pluralize(count, singular, plural)
        Liquid::Utils.to_number(count) == 1 ? singular : plural
      end

      def highlight(input, terms)
        return input if terms.to_s.empty?

        input.to_s.gsub(/#{Regexp.escape(terms.to_s)}/i) { |match| %(<strong class="highlight">#{match}</strong>) }
      end

      private

      def percent_encode(input, unsafe)
        input.to_s.gsub(unsafe) { |char| char.bytes.map { |byte| format('%%%02X', byte) }.join }
      end
    end
  end
end

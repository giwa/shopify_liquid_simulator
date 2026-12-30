# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    # A font is a Hash or Drop with family, weight, style and fallback_families.
    # Shopify's font library isn't available here, so every variant is assumed to exist.
    module FontFilters
      WEIGHTS = { 'normal' => 400, 'bold' => 700 }.freeze

      def font_url(font, format = 'woff2')
        family = property(font, 'family').to_s.downcase.gsub(/\W+/, '_')
        style = property(font, 'style').to_s[0] || 'n'
        cdn("fonts/#{family}/#{family}_#{style}#{property(font, 'weight').to_i / 100}.#{format}")
      end

      def font_face(font, options = {})
        return '' if font.nil? || property(font, 'system?')

        display = "\n  font-display: #{options['font_display']};" if options['font_display']
        <<~CSS.chomp
          @font-face {
            font-family: #{quote_family(property(font, 'family'))};
            font-weight: #{property(font, 'weight')};
            font-style: #{property(font, 'style')};#{display}
            src: url("#{font_url(font)}") format("woff2"),
                 url("#{font_url(font, 'woff')}") format("woff");
          }
        CSS
      end

      def font_modify(font, name, value)
        return if font.nil?

        base = %w[family fallback_families baseline_ratio weight style system?].to_h { |key| [key, property(font, key)] }
        return base.merge('style' => value) if name == 'style'

        weight = font_weight(base['weight'].to_i, value.to_s)
        base.merge('weight' => weight) if weight.between?(100, 900)
      end

      private

      def quote_family(family) = family.to_s.match?(/\A[\w-]+\z/) ? family : %("#{family}")

      # https://developer.mozilla.org/docs/Web/CSS/font-weight#meaning_of_relative_weights
      def font_weight(current, value)
        case value
        when /\A[+-]\d+\z/ then current + value.to_i
        when 'lighter' then { 100..500 => 100, 600..700 => 400 }.find { |range, _| range.cover?(current) }&.last || 700
        when 'bolder' then { 100..300 => 400, 400..500 => 700 }.find { |range, _| range.cover?(current) }&.last || 900
        else WEIGHTS.fetch(value) { value.to_i }
        end
      end
    end
  end
end

# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    # Prices are in the currency's subunit. The formats are the store's own
    # "HTML with/without currency" settings, read from the shop object.
    module MoneyFilters
      DEFAULT_FORMAT = '${{amount}}'
      DEFAULT_CURRENCY_FORMAT = '${{amount}} USD'
      PLACEHOLDER = /\{\{\s*(\w+)\s*\}\}/

      # name => [thousands separator, decimal separator, decimals]
      AMOUNTS = {
        'amount' => [',', '.', 2],
        'amount_no_decimals' => [',', nil, 0],
        'amount_with_comma_separator' => ['.', ',', 2],
        'amount_no_decimals_with_comma_separator' => ['.', nil, 0],
        'amount_with_apostrophe_separator' => ["'", '.', 2],
        'amount_no_decimals_with_space_separator' => [' ', nil, 0],
        'amount_with_space_separator' => [' ', ',', 2],
        'amount_with_period_and_space_separator' => [' ', '.', 2]
      }.freeze

      def money(input)
        format_money(input, money_format)
      end

      def money_with_currency(input)
        format_money(input, @context['shop.money_with_currency_format'] || DEFAULT_CURRENCY_FORMAT)
      end

      def money_without_currency(input)
        format_money(input, money_format[PLACEHOLDER] || '{{amount}}')
      end

      def money_without_trailing_zeros(input)
        format_money(input, money_format).sub(/[.,]00(?!\d)/, '')
      end

      def money_amount(input)
        return '' if input.nil? || input == ''

        (Liquid::Utils.to_number(input) / 100.0).to_s
      end

      def unit_price_with_measurement(input, measurement)
        price = input.is_a?(Numeric) ? money(input) : input
        value = property(measurement, 'reference_value')
        "#{price}/#{value unless value.nil? || value == 1}#{property(measurement, 'reference_unit')}"
      end

      private

      def money_format
        @context['shop.money_format'] || DEFAULT_FORMAT
      end

      def format_money(input, format)
        return '' if input.nil? || input == ''

        cents = Liquid::Utils.to_number(input)
        format.gsub(PLACEHOLDER) do
          thousands, decimal, digits = AMOUNTS.fetch(::Regexp.last_match(1), AMOUNTS['amount'])
          whole, fraction = Kernel.format("%.#{digits}f", cents/100r).split('.')
          [whole.gsub(/(\d)(?=(\d{3})+\z)/, "\\1#{thousands}"), fraction].compact.join(decimal)
        end
      end
    end
  end
end

# frozen_string_literal: true

require 'shopify_liquid_simulator/html'
%w[string color money localization url media font html resource metafield].each do |name|
  require "shopify_liquid_simulator/filters/#{name}"
end

module ShopifyLiquidSimulator
  # Shopify's filters on top of the ones the liquid gem ships.
  # Reference: https://shopify.dev/docs/api/liquid/filters
  module Filters
    include StringFilters
    include ColorFilters
    include MoneyFilters
    include LocalizationFilters
    include UrlFilters
    include MediaFilters
    include FontFilters
    include HtmlFilters
    include ResourceFilters
    include MetafieldFilters

    private

    # Reads a property from a Hash or a Drop, and nil from anything else.
    def property(object, name)
      object[name] if object.is_a?(Hash) || object.is_a?(Liquid::Drop)
    end

    def note_unsupported(name)
      ShopifyLiquidSimulator.unsupported(@context, 'filter', name)
    end
  end
end

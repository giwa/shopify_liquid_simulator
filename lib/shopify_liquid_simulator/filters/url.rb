# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    module UrlFilters
      def asset_url(name)
        cdn("shop/t/#{@context['theme.id'] || 1}/assets/#{name}?v=1")
      end

      def file_url(name) = cdn("shop/files/#{name}?v=1")
      def global_asset_url(name) = cdn("s/global/#{name}")
      def shopify_asset_url(name) = cdn("shopifycloud/storefront/assets/themes_support/#{name}")

      def payment_type_img_url(type)
        cdn("shopifycloud/storefront/assets/payment_icons/#{type}.svg")
      end

      def within(url, collection)
        handle = property(collection, 'handle')
        handle ? "/collections/#{handle}#{url}" : url
      end

      def sort_by(url, order) = "#{url}#{url.to_s.include?('?') ? '&' : '?'}sort_by=#{order}"
      def url_for_type(type) = "/collections/types?q=#{query_escape(type)}"
      def url_for_vendor(vendor) = "/collections/vendors?q=#{query_escape(vendor)}"

      private

      def cdn(path)
        "//#{@context.registers[:cdn_host] || @context['shop.permanent_domain'] || 'example.myshopify.com'}/cdn/#{path}"
      end

      def query_escape(value)
        CGI.escape(value.to_s).gsub('+', '%20')
      end
    end
  end
end

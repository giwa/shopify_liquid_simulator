# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    module ResourceFilters
      def item_count_for_variant(cart, variant_id)
        Array(property(cart, 'items')).sum { |item| property(item, 'variant_id') == variant_id ? property(item, 'quantity') : 0 }
      end

      def line_items_for(cart, resource)
        id = property(resource, 'id')
        Array(property(cart, 'items')).select { |item| [property(item, 'product_id'), property(item, 'variant_id')].include?(id) }
      end

      # The buyer's jurisdiction is unknown here, and Shopify returns every disclosure in that case.
      def applicable_disclosures(disclosures) = disclosures

      def standard_event_data(object, event_type, options = {})
        raise Liquid::ArgumentError, "unsupported event type '#{event_type}'" unless event_type == 'view'

        context = options['context']
        payload = if property(object, 'items') || property(object, 'item_count')
                    { context: context, cart: property(object, 'item_count').to_i.zero? ? nil : object }
                  elsif property(object, 'products_count')
                    { collection: { id: property(object, 'id'), handle: property(object, 'handle'),
                                    productsCount: property(object, 'products_count') } }
                  else
                    product_view(object, context)
                  end
        json(payload)
      end

      def structured_data(object)
        json(property(object, 'variants') ? product_data(object) : article_data(object))
      end

      private

      def product_view(product, context)
        selected = property(product, 'selected_variant')
        options = Array(property(selected, 'options')).zip(Array(property(product, 'options'))).map do |value, name|
          { name: name, value: value }
        end
        selected &&= { id: property(selected, 'id'), title: property(selected, 'title') }
        { product: { id: property(product, 'id'), title: property(product, 'title'), handle: property(product, 'handle'),
                     selectedVariant: selected }, context: context, selectedOptions: options }
      end

      def product_data(product)
        url = property(product, 'url') || "/products/#{property(product, 'handle')}"
        variants = property(product, 'variants').to_a
        data = {
          '@context' => 'http://schema.org/', '@id' => "#{url}#product",
          'brand' => { '@type' => 'Brand', 'name' => property(product, 'vendor') },
          'category' => property(product, 'type').to_s, 'description' => strip_html(property(product, 'description')),
          'image' => image_url(product, 'width' => 1920)&.to_s&.sub(%r{\A//}, 'https://'),
          'name' => property(product, 'title'), 'url' => "#{shop_url}#{url}"
        }.compact
        return data.merge('@type' => 'Product', 'offers' => offer(url, variants.first)).sort.to_h if variants.size <= 1

        data.merge('@id' => "#{url}#product", '@type' => 'ProductGroup', 'productGroupID' => property(product, 'id').to_s,
                   'hasVariant' => variants.map { |variant| variant_data(product, url, variant) }).sort.to_h
      end

      def variant_data(product, url, variant)
        { '@id' => "#{url}?variant=#{property(variant, 'id')}#variant", '@type' => 'Product',
          'name' => "#{property(product, 'title')} - #{property(variant, 'title')}", 'offers' => offer(url, variant) }
      end

      def offer(url, variant)
        url = "#{url}?variant=#{property(variant, 'id')}"
        { '@id' => "#{url}#offer", '@type' => 'Offer',
          'availability' => "http://schema.org/#{property(variant, 'available') ? 'InStock' : 'OutOfStock'}",
          'price' => format('%.2f', property(variant, 'price').to_i/100r),
          'priceCurrency' => @context['cart.currency.iso_code'] || @context['shop.currency'] || 'USD', 'url' => "#{shop_url}#{url}" }
      end

      def article_data(article)
        { '@context' => 'http://schema.org/', '@id' => "#{property(article, 'url')}#article", '@type' => 'Article',
          'author' => { '@type' => 'Person', 'name' => property(article, 'author') }, 'headline' => property(article, 'title'),
          'datePublished' => property(article, 'published_at'), 'url' => "#{shop_url}#{property(article, 'url')}" }
      end

      def shop_url = "https://#{@context['shop.permanent_domain'] || 'example.myshopify.com'}"
    end
  end
end

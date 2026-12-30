# frozen_string_literal: true

require 'uri'

module ShopifyLiquidSimulator
  class Server
    # Sorting and storefront filtering of a collection or of search results.
    # https://shopify.dev/docs/storefronts/themes/navigation-search/filtering/storefront-filtering
    #
    # Offers the filters availability, price and one per product option.
    class Facets
      PRICE = 'filter.v.price'
      AVAILABILITY = 'filter.v.availability'
      AVAILABILITY_LABELS = { '1' => 'In stock', '0' => 'Out of stock' }.freeze

      SORTS = {
        'title' => ->(product) { product.title.downcase }, 'price' => :price.to_proc, 'created' => ->(product) { product['created_at'].to_s }
      }.freeze

      attr_reader :sort_by

      def initialize(catalog, query, path, tags: [])
        @catalog = catalog
        @query = query
        @path = path
        @tags = tags
        @sort_by = query['sort_by']
        @tests = tests
      end

      def apply(products)
        list = matching(products)
        key, direction = @sort_by.to_s.split('-', 2)
        return list unless SORTS.key?(key)

        list = list.sort_by.with_index { |product, index| [SORTS[key].call(product), index] }
        direction == 'descending' ? list.reverse : list
      end

      def filters(products)
        names = products.flat_map(&:options).uniq - ['Title']
        [availability(products), price(products), *names.map { |name| option(products, name) }]
      end

      private

      def tests
        @query.keys.grep(/\Afilter\./).to_h do |param|
          values = Array(@query[param])
          [param, values.all?(&:empty?) ? nil : test(param, values)]
        end.compact
      end

      # Each test takes a variant. A product matches when one of its variants passes all of them.
      def test(param, values)
        case param
        when AVAILABILITY then ->(variant) { values.include?(variant.available ? '1' : '0') }
        when "#{PRICE}.gte" then ->(variant) { variant.price >= values.first.to_f * 100 }
        when "#{PRICE}.lte" then ->(variant) { variant.price <= values.first.to_f * 100 }
        when 'filter.p.vendor' then ->(variant) { values.include?(variant.product['vendor']) }
        when 'filter.p.product_type' then ->(variant) { values.include?(variant.product['type']) }
        when 'filter.p.tag' then ->(variant) { variant.product['tags'].intersect?(values) }
        when /\Afilter\.v\.option\.(.+)/
          name = @catalog.handleize(::Regexp.last_match(1))
          lambda do |variant|
            index = variant.product.options.index { |option| @catalog.handleize(option) == name }
            index && values.include?(variant.options[index])
          end
        else
          @catalog.report('filter parameter', param)
          nil
        end
      end

      def matching(products, except: nil)
        active = @tests.reject { |param, _| except && param.start_with?(except) }.values
        products.select do |product|
          (@tags - product['tags'].map { |tag| @catalog.handleize(tag) }).empty? &&
            product.variants.any? { |variant| active.all? { |test| test.call(variant) } }
        end
      end

      def availability(products) = list('Availability', AVAILABILITY, AVAILABILITY_LABELS, products)

      def option(products, name)
        param = "filter.v.option.#{@catalog.handleize(name).tr('-', '_')}"
        values = products.flat_map { |product| product.options.index(name)&.then { |i| product.variants.map { |v| v.options[i] } } || [] }.uniq
        swatches = products.map(&:swatches).reduce({}, :merge)
        list(name, param, values.to_h { |value| [value, value] }, products, swatches)
      end

      def list(label, param, labels, products, swatches = {})
        active = Array(@query[param])
        others = matching(products, except: param)
        values = labels.map do |value, text|
          only = test(param, [value])
          { 'param_name' => param, 'value' => value, 'label' => text, 'active' => active.include?(value),
            'count' => others.count { |product| product.variants.any?(&only) }, 'url_to_add' => url(param => active | [value]),
            'url_to_remove' => url(param => active - [value]), 'display' => nil, 'swatch' => @catalog.swatch(swatches[value]), 'image' => nil }
        end
        { 'label' => label, 'param_name' => param, 'operator' => 'OR', 'type' => 'list', 'values' => values,
          'active_values' => values.select { |value| value['active'] }, 'inactive_values' => values.reject { |value| value['active'] },
          'presentation' => swatches.empty? ? 'text' : 'swatch', 'url_to_remove' => url(param => []) }
      end

      def price(products)
        bound = lambda do |name|
          value = Array(@query["#{PRICE}.#{name}"]).first.to_s
          { 'param_name' => "#{PRICE}.#{name}", 'value' => value.empty? ? nil : (value.to_f * 100).round }
        end
        { 'label' => 'Price', 'param_name' => PRICE, 'type' => 'price_range', 'operator' => nil, 'values' => [], 'active_values' => [],
          'inactive_values' => [], 'min_value' => bound.call('gte'), 'max_value' => bound.call('lte'),
          'range_max' => products.map(&:price_max).max || 0, 'url_to_remove' => url("#{PRICE}.gte" => [], "#{PRICE}.lte" => []) }
      end

      def url(changes)
        query = @query.except('page', 'section_id', 'sections').merge(changes).reject { |_, value| value == [] }
        query.empty? ? @path : "#{@path}?#{URI.encode_www_form(query)}"
      end
    end
  end
end

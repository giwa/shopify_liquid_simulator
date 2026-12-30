# frozen_string_literal: true

module ShopifyLiquidSimulator
  class Server
    # Finds what contains all the words. Shopify's relevance, typing tolerance and synonyms are not simulated.
    class Search
      TYPES = %w[product page article].freeze
      SUGGESTED = %w[product collection page article].freeze

      def initialize(catalog, query)
        @catalog = catalog
        @query = query
        @terms = query['q'].to_s.strip
      end

      def results
        types = @query['type'].to_s.empty? ? TYPES : TYPES & @query['type'].split(',')
        facets = Facets.new(@catalog, @query, @catalog.path)
        products = types.include?('product') ? find('product') : []
        hits = facets.apply(products) + (types - ['product']).flat_map { |type| find(type) }
        options = { 'relevance' => 'Relevance' }.merge(Collection::SORTS.slice('price-ascending', 'price-descending'))
        Resource.new('search', {
                       'terms' => @terms, 'performed' => @query.key?('q'), 'results' => hits, 'results_count' => hits.size, 'types' => types,
                       'filters' => products.empty? ? [] : facets.filters(products), 'default_sort_by' => 'relevance',
                       'sort_by' => @query['sort_by'] || 'relevance', 'sort_options' => options.map { |value, name| { 'name' => name, 'value' => value } }
                     }, @catalog)
      end

      def predictive
        resources = SUGGESTED.to_h { |type| ["#{type}s", suggested[type] || []] }
        Resource.new('predictive_search', { 'performed' => !@terms.empty?, 'terms' => @terms, 'types' => suggested.keys, 'resources' => resources }, @catalog)
      end

      # https://shopify.dev/docs/api/ajax/reference/predictive-search
      def suggestions
        found = suggested
        { 'resources' => { 'results' => { 'queries' => [],
                                          'products' => found.fetch('product', []).map { |product| product_json(product) },
                                          'collections' => found.fetch('collection', []).map { |item| summary(item, 'description') },
                                          'pages' => found.fetch('page', []).map { |item| summary(item, 'content', 'author') },
                                          'articles' => found.fetch('article', []).map { |item| article_json(item) } } } }
      end

      private

      def suggested
        @suggested ||= begin
          types = (@query['resources[type]'] || 'query,product,collection,page').split(',')
          limit = (@query['resources[limit]'] || 10).to_i.clamp(1, 10)
          left = limit
          (SUGGESTED & types).to_h do |type|
            hits = find(type)
            hits = hits.select(&:available) if type == 'product' && @query['resources[options][unavailable_products]'] == 'hide'
            hits = hits.first(@query['resources[limit_scope]'] == 'each' ? limit : left)
            left -= hits.size
            [type, hits]
          end
        end
      end

      def find(type)
        words = @terms.downcase.split
        return [] if words.empty?

        @catalog.public_send("#{type}s").select do |item|
          text = [item['title'], item['content'], item['description'], item['vendor'], item['type'], item['tags']].flatten.join(' ').downcase
          words.all? { |word| text.include?(word) }
        end
      end

      def money(cents) = format('%.2f', cents/100r)

      def summary(item, body, *more)
        { 'body' => item[body], 'handle' => item['handle'], 'id' => item['id'], 'published_at' => item['published_at'], 'title' => item['title'],
          'url' => item.url, 'featured_image' => image_json(item.respond_to?(:featured_image) ? item.featured_image : nil) }
          .merge(more.to_h { |name| [name, item[name]] })
      end

      def article_json(article)
        summary(article, 'content', 'author', 'tags').merge('summary_html' => article['excerpt'], 'image' => image_url(article.image))
      end

      def product_json(product)
        summary(product, 'description', 'vendor', 'type', 'tags').merge(
          'available' => product.available, 'price' => money(product.price), 'price_min' => money(product.price_min),
          'price_max' => money(product.price_max), 'compare_at_price_min' => money(product.compare_at_price_min),
          'compare_at_price_max' => money(product.compare_at_price_max), 'image' => image_url(product.featured_image), 'variants' => []
        )
      end

      def image_url(image) = image && @catalog.file_url(image['src'])

      def image_json(image)
        { 'alt' => image && image['alt'], 'aspect_ratio' => image&.aspect_ratio, 'height' => image && image['height'], 'url' => image_url(image),
          'width' => image && image['width'] }
      end
    end
  end
end

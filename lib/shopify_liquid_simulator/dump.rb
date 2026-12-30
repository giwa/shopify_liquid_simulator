# frozen_string_literal: true

require 'bigdecimal'
require 'fileutils'
require 'json'
require 'net/http'
require 'open3'
require 'tmpdir'
require 'uri'

module ShopifyLiquidSimulator
  # Saves a store's data in the simulator's format, through `shopify store execute`.
  # It only runs queries: the CLI refuses mutations unless told otherwise, and this never does.
  # Customers, orders and blog comments are not requested.
  class Dump
    PAGE = 'pageInfo { hasNextPage endCursor }'
    METAFIELDS = 'metafields(first: 30) { nodes { namespace key type jsonValue } pageInfo { hasNextPage } }'
    IMAGE = 'url altText width height'

    SHOP = <<~GRAPHQL
      query { shop { name description contactEmail currencyCode primaryDomain { host } billingAddress { country countryCodeV2 } currencyFormats { moneyFormat moneyWithCurrencyFormat }
        shopPolicies { type title body } } shopLocales { locale name primary published } }
    GRAPHQL

    # name => query of a list. Page sizes keep each query under the Admin API's limit of 1,000 points.
    LISTS = {
      'products' => <<~GRAPHQL,
        query ($after: String) { products(first: 10, after: $after, query: "status:active AND published_status:published") { #{PAGE} nodes {
          id legacyResourceId handle title vendor productType tags descriptionHtml templateSuffix createdAt publishedAt isGiftCard
          options { name optionValues { name swatch { color image { image { #{IMAGE} } } } } }
          media(first: 20) { nodes { id mediaContentType alt ... on MediaImage { image { #{IMAGE} } } } pageInfo { hasNextPage } }
          #{METAFIELDS} } } }
      GRAPHQL
      'productVariants' => <<~GRAPHQL,
        query ($after: String) { productVariants(first: 50, after: $after) { #{PAGE} nodes {
          id legacyResourceId title sku barcode price compareAtPrice taxable availableForSale inventoryQuantity inventoryPolicy
          product { id } selectedOptions { value } media(first: 1) { nodes { id } }
          inventoryItem { tracked requiresShipping measurement { weight { unit value } } }
          metafields(first: 10) { nodes { namespace key type jsonValue } pageInfo { hasNextPage } } } } }
      GRAPHQL
      'collections' => <<~GRAPHQL,
        query ($after: String) { collections(first: 20, after: $after, query: "published_status:published") { #{PAGE} nodes {
          id legacyResourceId handle title descriptionHtml templateSuffix image { #{IMAGE} } #{METAFIELDS} } } }
      GRAPHQL
      'pages' => <<~GRAPHQL,
        query ($after: String) { pages(first: 20, after: $after, query: "published_status:published") { #{PAGE} nodes {
          id handle title body templateSuffix publishedAt #{METAFIELDS} } } }
      GRAPHQL
      'blogs' => <<~GRAPHQL,
        query ($after: String) { blogs(first: 20, after: $after) { #{PAGE} nodes { id handle title templateSuffix #{METAFIELDS} } } }
      GRAPHQL
      'articles' => <<~GRAPHQL,
        query ($after: String) { articles(first: 20, after: $after, query: "published_status:published") { #{PAGE} nodes {
          id handle title body summary tags templateSuffix publishedAt author { name } blog { id } image { #{IMAGE} } #{METAFIELDS} } } }
      GRAPHQL
      'menus' => <<~GRAPHQL,
        query ($after: String) { menus(first: 20, after: $after) { #{PAGE} nodes { handle title
          items { title url items { title url items { title url } } } } } }
      GRAPHQL
      'files' => <<~GRAPHQL,
        query ($after: String) { files(first: 100, after: $after, query: "media_type:IMAGE") { #{PAGE} nodes {
          id ... on MediaImage { image { #{IMAGE} } } } } }
      GRAPHQL
      'metaobjectDefinitions' => 'query ($after: String) { metaobjectDefinitions(first: 50, after: $after) ' \
                                 "{ #{PAGE} nodes { type } } }"
    }.freeze

    COLLECTION_PRODUCTS = <<~GRAPHQL.freeze
      query ($after: String, $id: ID!) { collection(id: $id) { products(first: 250, after: $after) { #{PAGE} nodes { id } } } }
    GRAPHQL

    METAOBJECTS = <<~GRAPHQL.freeze
      query ($after: String, $type: String!) { metaobjects(first: 20, after: $after, type: $type) { #{PAGE} nodes {
        id type handle fields { key type jsonValue } } } }
    GRAPHQL

    SCOPES = 'read_products,read_inventory,read_content,read_online_store_navigation,read_files,read_metaobjects,read_locales,read_legal_policies'

    class Failed < StandardError; end

    # execute takes a query and its variables, and returns the data. The default runs the Shopify CLI.
    def initialize(store:, out:, images: false, log: $stderr, execute: nil, download: nil)
      raise ArgumentError, "'#{store}' is not a store domain such as example.myshopify.com" unless store.match?(/\A[\w-]+(\.[\w-]+)+\z/)

      @store = store
      @out = out
      @images = images
      @log = log
      @execute = execute || method(:run_cli)
      @download = download || method(:fetch)
      @sources = {}
    end

    def run
      lists = LISTS.to_h { |name, query| [name, all(query, name)] }
      lists['metaobjects'] = lists['metaobjectDefinitions'].flat_map { |definition| all(METAOBJECTS, 'metaobjects', 'type' => definition['type']) }
      lists['collections'].each do |collection|
        collection['products'] = all(COLLECTION_PRODUCTS, 'collection', 'products', 'id' => collection['id']).map { |product| product['id'] }
      end
      shop = query(SHOP)
      warn_about_cuts(lists)
      @handles = handles(lists)

      FileUtils.mkdir_p(@out)
      @domain = shop.dig('shop', 'primaryDomain', 'host')
      write('shop', shop(shop['shop']))
      write('localization', localization(shop))
      write('products', products(lists))
      write('collections', lists['collections'].map { |collection| collection(collection) })
      write('pages', lists['pages'].map { |page| page(page) })
      write('blogs', blogs(lists))
      write('menus', lists['menus'].map { |menu| { 'handle' => menu['handle'], 'title' => menu['title'], 'links' => links(menu['items']) } })
      write('images', lists['files'].filter_map { |file| image(file['image']) }.to_h { |image| [File.basename(image['src']), image.except('src')] })
      write('metaobjects', metaobjects(lists['metaobjects']))
      download_images if @images
      @log&.puts('Customers, orders and comments are never saved. The sample customers and orders are used instead.')
    end

    private

    def query(text, variables = {}) = @execute.call(text, variables)

    # All pages of the list at path.
    def all(text, *path, **variables)
      variables = path.pop.merge(variables) if path.last.is_a?(Hash)
      items = []
      after = nil
      loop do
        list = query(text, variables.merge('after' => after)).dig(*path) or break
        items.concat(list['nodes'])
        break unless list['pageInfo']['hasNextPage']

        after = list['pageInfo']['endCursor']
      end
      @log&.puts("#{path.first}: #{items.size}")
      items
    end

    def run_cli(text, variables)
      Dir.mktmpdir do |directory|
        files = { 'query.graphql' => text, 'variables.json' => JSON.generate(variables) }
        files.each { |name, content| File.write(File.join(directory, name), content) }
        output = File.join(directory, 'output.json')
        message, status = Open3.capture2e('shopify', 'store', 'execute', '--store', @store, '--json', '--output-file', output,
                                          '--query-file', File.join(directory, 'query.graphql'),
                                          '--variable-file', File.join(directory, 'variables.json'))
        unless status.success? && File.file?(output)
          raise Failed, "shopify store execute failed. Sign in first with:\n  shopify store auth --store #{@store} --scopes #{SCOPES}\n#{message}"
        end

        result = JSON.parse(File.read(output, encoding: 'UTF-8'))
        raise Failed, "The Admin API answered: #{JSON.generate(result['errors'])}" if result['errors']

        result['data'] || result
      end
    rescue Errno::ENOENT
      raise Failed, 'The Shopify CLI is not installed. See https://shopify.dev/docs/api/shopify-cli'
    end

    def write(name, data) = File.write(File.join(@out, "#{name}.json"), "#{JSON.pretty_generate(data)}\n")

    def warn_about_cuts(lists)
      lists.each do |name, items|
        items.each do |item|
          %w[media metafields].each do |part|
            cut = item[part].is_a?(Hash) && item[part].dig('pageInfo', 'hasNextPage')
            @log&.puts("Warning: #{name} #{item['handle'] || item['id']} has more #{part} than were saved") if cut
          end
        end
      end
    end

    # What each global id is called in the data, to turn references into handles.
    def handles(lists)
      blogs = lists['blogs'].to_h { |blog| [blog['id'], blog['handle']] }
      named = %w[products collections pages blogs].flat_map { |name| lists[name].map { |item| [item['id'], item['handle']] } }
      named += lists['productVariants'].map { |variant| [variant['id'], number(variant)] }
      named += lists['articles'].map { |article| [article['id'], "#{blogs[article['blog']['id']]}/#{article['handle']}"] }
      named += lists['metaobjects'].map { |object| [object['id'], "#{object['type']}/#{object['handle']}"] }
      named += lists['files'].filter_map { |file| [file['id'], image(file['image'])] if file['image'] }
      named.to_h
    end

    def number(item) = (item['legacyResourceId'] || item['id'][/\d+\z/]).to_i
    def cents(amount) = amount && (BigDecimal(amount.to_s) * 100).to_i

    def image(data, **more)
      return unless data && data['url']

      name = URI.decode_www_form_component(File.basename(URI(data['url']).path))
      @sources[name] = data['url']
      { 'src' => "files/#{name}", 'alt' => data['altText'], 'width' => data['width'], 'height' => data['height'] }.merge(more)
    end

    def metafields(item)
      item.dig('metafields', 'nodes').to_a.group_by { |field| field['namespace'] }
          .transform_values { |fields| fields.to_h { |field| [field['key'], field_value(field)] } }
    end

    def field_value(field)
      value = field['jsonValue']
      value = value.is_a?(Array) ? value.filter_map { |item| @handles[item] } : @handles[value] if field['type'].include?('_reference')
      { 'type' => field['type'], 'value' => value }
    end

    def shop(data)
      policies = data['shopPolicies'].map do |policy|
        { 'handle' => policy['type'].downcase.tr('_', '-'), 'title' => policy['title'], 'body' => policy['body'] }
      end
      { 'name' => data['name'], 'description' => data['description'].to_s, 'email' => data['contactEmail'], 'currency' => data['currencyCode'],
        'money_format' => data.dig('currencyFormats', 'moneyFormat'),
        'money_with_currency_format' => data.dig('currencyFormats', 'moneyWithCurrencyFormat'), 'policies' => policies }
    end

    # shortcut: only the shop's own country is saved; edit the file when a theme's country selector matters
    def localization(data)
      languages = data['shopLocales'].select { |locale| locale['published'] || locale['primary'] }.map do |locale|
        { 'iso_code' => locale['locale'], 'name' => locale['name'], 'endonym_name' => locale['name'], 'primary' => locale['primary'],
          'root_url' => locale['primary'] ? '/' : "/#{locale['locale'].downcase}" }
      end
      country = data.dig('shop', 'billingAddress')
      { 'available_languages' => languages,
        'available_countries' => [{ 'iso_code' => country['countryCodeV2'], 'name' => country['country'], 'currency' => data.dig('shop', 'currencyCode') }] }
    end

    def products(lists)
      variants = lists['productVariants'].group_by { |variant| variant['product']['id'] }
      lists['products'].map do |product|
        images = product['media']['nodes'].filter_map { |media| [media['id'], image(media['image'])] if media['image'] }.to_h
        others = product['media']['nodes'].map { |media| media['mediaContentType'] }.uniq - ['IMAGE']
        @log&.puts("Warning: #{product['handle']}: #{others.join(', ')} media are not saved") unless others.empty?
        {
          'id' => number(product), 'handle' => product['handle'], 'title' => product['title'], 'vendor' => product['vendor'],
          'type' => product['productType'], 'tags' => product['tags'], 'description' => product['descriptionHtml'],
          'template_suffix' => product['templateSuffix'].to_s.empty? ? nil : product['templateSuffix'], 'gift_card?' => product['isGiftCard'],
          'created_at' => product['createdAt'], 'published_at' => product['publishedAt'],
          'options' => product['options'].map { |option| option['name'] }, 'swatches' => swatches(product['options']),
          'variants' => variants.fetch(product['id'], []).map { |variant| variant(variant, images) }, 'images' => images.values,
          'metafields' => metafields(product)
        }
      end
    end

    def swatches(options)
      options.flat_map { |option| option['optionValues'] }.filter_map do |value|
        swatch = value['swatch'] or next
        [value['name'], { 'color' => swatch['color'], 'image' => image(swatch.dig('image', 'image'))&.fetch('src') }]
      end.to_h
    end

    def variant(data, images)
      item = data['inventoryItem']
      weight = item.dig('measurement', 'weight') || { 'value' => 0, 'unit' => 'KILOGRAMS' }
      unit, grams = { 'GRAMS' => ['g', 1], 'KILOGRAMS' => ['kg', 1000], 'OUNCES' => ['oz', 28.349523125], 'POUNDS' => ['lb', 453.59237] }[weight['unit']]
      {
        'id' => number(data), 'title' => data['title'], 'options' => data['selectedOptions'].map { |option| option['value'] },
        'price' => cents(data['price']), 'compare_at_price' => cents(data['compareAtPrice']), 'sku' => data['sku'].to_s, 'barcode' => data['barcode'],
        'available' => data['availableForSale'], 'inventory_quantity' => data['inventoryQuantity'] || 0,
        'inventory_policy' => data['inventoryPolicy'].downcase, 'inventory_management' => ('shopify' if item['tracked']),
        'taxable' => data['taxable'], 'requires_shipping' => item['requiresShipping'], 'weight' => (weight['value'] * grams).round, 'weight_unit' => unit,
        'image' => images.dig(data['media']['nodes'].first&.fetch('id'), 'src'), 'metafields' => metafields(data)
      }
    end

    def basics(item)
      { 'id' => number(item), 'handle' => item['handle'], 'title' => item['title'],
        'template_suffix' => item['templateSuffix'].to_s.empty? ? nil : item['templateSuffix'], 'metafields' => metafields(item) }
    end

    def collection(data)
      basics(data).merge('description' => data['descriptionHtml'], 'image' => image(data['image']),
                         'products' => data['products'].filter_map { |id| @handles[id] })
    end

    def page(data) = basics(data).merge('content' => data['body'], 'published_at' => data['publishedAt'])

    def blogs(lists)
      articles = lists['articles'].group_by { |article| article['blog']['id'] }
      lists['blogs'].map do |blog|
        newest_first = articles.fetch(blog['id'], []).sort_by { |article| article['publishedAt'].to_s }.reverse
        basics(blog).merge('articles' => newest_first.map do |article|
          basics(article).merge('content' => article['body'], 'excerpt' => article['summary'].to_s, 'tags' => article['tags'],
                                'author' => article.dig('author', 'name'), 'published_at' => article['publishedAt'], 'image' => image(article['image']))
        end)
      end
    end

    # Links to the store itself become paths.
    def links(items)
      items.to_a.map do |item|
        uri = URI(item['url'].to_s)
        own = [nil, @store, @domain].include?(uri.host)
        { 'title' => item['title'], 'url' => if own
                                               [uri.path.empty? ? '/' : uri.path, uri.query].compact.join('?')
                                             else
                                               item['url']
                                             end,
          'links' => links(item['items']) }
      end
    end

    def metaobjects(items)
      items.group_by { |item| item['type'] }.transform_values do |entries|
        entries.to_h { |entry| [entry['handle'], entry['fields'].to_h { |field| [field['key'], field_value(field)] }] }
      end
    end

    def download_images
      directory = File.join(@out, 'files')
      FileUtils.mkdir_p(directory)
      @sources.each do |name, url|
        content = @download.call(URI(url))
        content ? File.binwrite(File.join(directory, name), content) : @log&.puts("Warning: could not download #{url}")
      end
    end

    # Images are public files on Shopify's CDN.
    def fetch(uri)
      return unless uri.scheme == 'https' && uri.host == 'cdn.shopify.com'

      response = Net::HTTP.get_response(uri)
      response.body if response.is_a?(Net::HTTPSuccess)
    end
  end
end

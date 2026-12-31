# frozen_string_literal: true

module ShopifyLiquidSimulator
  class Server
    # The store as one request sees it: the data as Liquid objects, with the
    # request's language, page, cart and customer. Built anew for every request.
    class Catalog
      CURRENCY_SYMBOLS = { 'USD' => '$', 'JPY' => '¥', 'EUR' => '€', 'GBP' => '£' }.freeze

      WITHOUT_SUBUNITS = %w[BIF CLP DJF GNF JPY KMF KRW PYG RWF UGX VND VUV XAF XOF XPF].freeze

      HANDLES = Object.new.extend(Filters::StringFilters)

      attr_reader :data, :request

      def initialize(data, request, report)
        @data = data
        @request = request
        @report = report
        @products = {}
        @collections = {}
        @page_objects = {}
      end

      def report(kind, name) = @report.add(kind, name, @request.path)
      def missing(property) = report('object', property)
      def path = @request.path
      def handleize(text) = HANDLES.handleize(text)

      # The site's root is /, or for example /ja when the page is in another language.
      def url(path) = path == '/' ? "#{@request.root}/" : "#{@request.root}#{path}"

      def file_url(src)
        return src if src.nil? || src.match?(%r{\A(?:https?:)?/})

        "//#{@request.host}/cdn/shop/#{src}"
      end

      # What the page is about, for example its product.
      attr_reader :page_objects

      def page_object(name) = @page_objects[name]

      def product(handle)
        @products.fetch(handle) { @products[handle] = record('products', handle)&.then { |data| Product.new(data, self) } }
      end

      def products = @data['products'].map { |product| product(product['handle']) }
      def product_by_id(id) = products.find { |product| product['id'].to_s == id.to_s }

      def variant(id)
        @variants ||= products.flat_map(&:variants).to_h { |variant| [variant['id'].to_s, variant] }
        @variants[id.to_s]
      end

      # ?variant= and ?option_values= select a variant of the page's product.
      def selected_variant(product)
        return unless product == page_object('product')

        query = @request.query
        return product.variants.find { |variant| variant['id'].to_s == query['variant'] } if query['variant']

        wanted = query['option_values'].to_s.split(',')
        return if wanted.empty?

        names = product.options_with_values.map { |option| option.values.find { |value| wanted.include?(value['id'].to_s) }&.name }
        product.variants.find { |variant| variant.options == names }
      end

      # ?selling_plan= selects a plan of the page's product.
      def selected_selling_plan(product)
        return unless product == page_object('product')

        product.selling_plan_groups.flat_map(&:selling_plans).find { |plan| plan['id'].to_s == @request.query['selling_plan'] }
      end

      # Whole units in a currency without subunits. Shopify's documented examples round discounts down.
      def round_down(amount)
        step = WITHOUT_SUBUNITS.include?(@data['shop']['currency']) ? 100 : 1
        (amount / step).floor * step
      end

      # /collections/all exists in every store.
      def collection(handle)
        @collections.fetch(handle) do
          data = record('collections', handle)
          data ||= { 'id' => 0, 'handle' => 'all', 'title' => 'Products' } if handle == 'all'
          @collections[handle] = data && Collection.new(data, self)
        end
      end

      def collections = @data['collections'].map { |collection| collection(collection['handle']) }
      def page(handle) = record('pages', handle)&.then { |data| Page.new(data, self) }
      def pages = @data['pages'].map { |page| page(page['handle']) }
      def blog(handle, tags: []) = record('blogs', handle)&.then { |data| Blog.new(data, self, tags: tags) }
      def blogs = @data['blogs'].map { |blog| blog(blog['handle']) }
      def linklist(handle) = record('menus', handle)&.then { |data| Linklist.new(data, self) }

      def article(handle)
        blog, name = handle.split('/', 2)
        blog(blog)&.all&.find { |article| article.handle == "#{blog}/#{name}" }
      end

      def articles = blogs.flat_map(&:all)

      # Sources in theme settings look like shopify://shop_images/x.jpg.
      def image(source)
        return if source.empty?

        name = source.sub(%r{\Ashopify://(?:shop_images|files/\w+)/}, '').sub(%r{\Afiles/}, '')
        Image.new({ 'src' => "files/#{name}", 'id' => StoreData.id_for(name) }.merge(@data['images'][name] || {}), self)
      end

      def video(source)
        report('object', 'video settings')
        name = source.split('/').last.to_s
        Media.new({ 'media_type' => 'video', 'id' => StoreData.id_for(name), 'sources' => [], 'alt' => nil, 'duration' => 0, 'position' => 1,
                    'aspect_ratio' => 1.778, 'preview_image' => { 'src' => "files/#{name}.jpg", 'width' => 1920, 'height' => 1080 } }, self)
      end

      def metaobject(type, handle)
        fields = @data['metaobjects'].dig(type, handle)
        fields && Metaobject.new(type, handle, fields, self)
      end

      def metaobjects_of(type)
        entries = @data['metaobjects'][type] or return
        all = -> { entries.keys.map { |handle| metaobject(type, handle) } }
        Lookup.new(all) { |name| { 'values' => all, 'values_count' => -> { entries.size } }[name]&.call || metaobject(type, name) }
      end

      def metafields(namespaces)
        groups = (namespaces || {}).transform_values { |fields| metafield_group(fields) }
        groups.default = {}
        groups
      end

      def metafield_group(fields) = fields.transform_values { |field| Metafield.new(field, self) }

      # References hold the handle of what they point to.
      def metafield_value(type, value)
        return value.map { |item| metafield_value(type.delete_prefix('list.'), item) }.compact if type.start_with?('list.') && value.is_a?(Array)

        case type
        when 'product_reference' then product(value)
        when 'variant_reference' then variant(value)
        when 'collection_reference' then collection(value)
        when 'page_reference' then page(value)
        when 'article_reference' then article(value)
        when 'metaobject_reference', 'mixed_reference' then metaobject(*value.split('/', 2))
        when 'file_reference' then value.is_a?(Hash) ? Image.new(value, self) : image(value)
        when 'color' then Filters::ColorDrop.new(value)
        else value
        end
      end

      def swatch(data)
        return unless data

        Resource.new('swatch', { 'color' => data['color'] && Filters::ColorDrop.new(data['color']), 'image' => data['image'] && image(data['image']) }, self)
      end

      # Settings and menus link with shopify://products/x or with a path.
      def link_url(value)
        return if value.empty?

        path = value.start_with?('shopify://') ? "/#{value.delete_prefix('shopify://')}" : value
        path = path.sub('/shop_images/', '/cdn/shop/files/')
        path.start_with?('/') && !path.start_with?('//') ? url(path) : path
      end

      def resolve_url(path)
        case path.split(/[?#]/).first
        when %r{\A/products/([^/]+)\z}, %r{\A/collections/[^/]+/products/([^/]+)\z} then product(::Regexp.last_match(1))
        when %r{\A/collections/([^/]+)\z} then collection(::Regexp.last_match(1))
        when %r{\A/pages/([^/]+)\z} then page(::Regexp.last_match(1))
        when %r{\A/blogs/([^/]+)\z} then blog(::Regexp.last_match(1))
        when %r{\A/blogs/([^/]+/[^/]+)\z} then article(::Regexp.last_match(1))
        when %r{\A/policies/([^/]+)\z} then policy(::Regexp.last_match(1))
        end
      end

      def policies = @policies ||= (@data['shop']['policies'] || []).map { |policy| Resource.new('policy', policy_defaults(policy), self) }
      def policy(handle) = policies.find { |policy| policy['handle'] == handle }

      def shop
        @shop ||= begin
          host = @request.host
          currency = currency_named(@data['shop']['currency'] || 'USD')
          defaults = {
            'id' => 1, 'description' => '', 'email' => 'shop@example.com', 'phone' => nil, 'money_format' => '${{amount}}',
            'money_with_currency_format' => '${{amount}} USD', 'currency' => 'USD', 'customer_accounts_enabled' => true,
            'customer_accounts_optional' => true, 'enabled_payment_types' => %w[visa master american_express], 'taxes_included' => false,
            'password_message' => '', 'accepts_gift_cards' => false, 'metafields' => {}, 'weight_unit' => 'kg',
            'url' => @request.origin, 'secure_url' => @request.origin, 'domain' => host, 'permanent_domain' => host,
            'products_count' => @data['products'].size, 'collections_count' => @data['collections'].size
          }
          named = policies.to_h { |policy| [policy['handle'].tr('-', '_'), policy] }
          policy_names = %w[refund_policy shipping_policy privacy_policy terms_of_service subscription_policy].to_h { |name| [name, named[name]] }
          Resource.new('shop', defaults.merge(@data['shop']).merge(policy_names).merge(
                                 'policies' => policies, 'currency_object' => currency, 'enabled_currencies' => currencies,
                                 'address' => Address.new(@data['shop']['address'] || {}, self),
                                 'brand' => brand, 'vendors' => products.map { |product| product['vendor'] }.uniq,
                                 'types' => products.map { |product| product['type'] }.uniq, 'locale' => locale,
                                 'published_locales' => languages, 'enabled_locales' => languages, 'metaobjects' => metaobjects
                               ), self)
        end
      end

      def metaobjects = Lookup.new { |type| metaobjects_of(type) }

      def languages
        @languages ||= @data['localization']['available_languages'].map do |language|
          Resource.new('shop_locale', { 'primary' => false, 'direction' => 'ltr' }.merge(language), self)
        end
      end

      def language = languages.find { |language| language['iso_code'] == locale } || languages.first
      def locale = @request.locale

      def countries
        @countries ||= @data['localization']['available_countries'].map do |country|
          Resource.new('country', { 'unit_system' => 'metric', 'popular?' => false, 'continent' => nil, 'market' => nil, 'provinces' => [],
                                    'available_languages' => languages }.merge(country)
                                    .merge('currency' => currency_named(country['currency'] || @data['shop']['currency'])), self)
        end
      end

      def country = countries.find { |country| country['iso_code'] == @request.session.country } || countries.first

      def localization
        market = Resource.new('market', { 'id' => 1, 'handle' => 'primary', 'metafields' => {} }, self)
        Resource.new('localization', { 'available_countries' => countries, 'available_languages' => languages, 'country' => country,
                                       'language' => language, 'market' => market }, self)
      end

      def cart = @cart ||= CartDrop.new(@request.session.cart, self)
      def customer = @customer ||= @request.session.customer&.then { |data| Customer.new(data, self) }

      private

      def record(kind, handle) = @data[kind].find { |item| item['handle'] == handle }

      def policy_defaults(policy) = { 'id' => policy['handle'], 'url' => url("/policies/#{policy['handle']}") }.merge(policy)

      def currency_named(code)
        Resource.new('currency', { 'iso_code' => code, 'symbol' => CURRENCY_SYMBOLS.fetch(code, code), 'name' => code }, self)
      end

      def currencies = @data['localization']['available_countries'].filter_map { |country| country['currency'] }.uniq.map { |c| currency_named(c) }

      def brand
        data = { 'slogan' => nil, 'short_description' => nil, 'favicon_url' => nil, 'colors' => {}, 'metafields' => {}, 'cover_image' => nil,
                 'logo' => nil, 'square_logo' => nil }.merge(@data['shop']['brand'] || {})
        %w[cover_image logo square_logo favicon_url].each { |name| data[name] = image(data[name]) if data[name].is_a?(String) }
        Resource.new('brand', data, self)
      end
    end
  end
end

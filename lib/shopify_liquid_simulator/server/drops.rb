# frozen_string_literal: true

require 'json'

module ShopifyLiquidSimulator
  class Server
    # Properties per object, from https://github.com/Shopify/theme-liquid-docs (MIT).
    DOCUMENTED = JSON.parse(File.read(File.join(__dir__, 'documented_properties.json'))).freeze

    # An object that Liquid sees. It answers with the properties computed by its
    # class, then with what the data holds. A property that Shopify documents and
    # neither has is reported.
    class Resource < Liquid::Drop
      DEFAULTS = {}.freeze

      def initialize(object, data, catalog)
        super()
        @object = object
        @data = self.class::DEFAULTS.merge(data)
        @catalog = catalog
      end

      def liquid_method_missing(name)
        return @data[name] if @data.key?(name)

        @catalog.missing("#{@object}.#{name}") if DOCUMENTED[@object]&.include?(name)
        nil
      end

      # What a search result is.
      def object_type = @object
      def metafields = @metafields ||= @catalog.metafields(@data['metafields'])
      def ==(other) = other.is_a?(Resource) && other.identity == identity
      alias eql? ==
      def hash = identity.hash
      def to_s = (@data['name'] || @data['title'] || @data['handle']).to_s
      def to_json(*) = JSON.generate(as_json)

      protected

      def identity = [@object, @data['id'] || @data['handle'] || @data]

      private

      def as_json = { 'error' => 'json not allowed for this object' }
      def url_for(path) = @catalog.url(path)
    end

    class Metafield < Resource
      def initialize(data, catalog) = super('metafield', data, catalog)
      def value = @value ||= @catalog.metafield_value(@data['type'].to_s, @data['value'])
      def list? = @data['type'].to_s.start_with?('list.')
      def to_s = value.to_s

      private

      def as_json = @data['value']
    end

    class Metaobject < Resource
      def initialize(type, handle, fields, catalog)
        super('metaobject', { 'id' => StoreData.id_for("#{type}/#{handle}"), 'fields' => fields }, catalog)
        @type = type
        @handle = handle
      end

      def system = { 'type' => @type, 'handle' => @handle, 'id' => @data['id'], 'url' => nil, 'template_suffix' => nil }
      def liquid_method_missing(name) = (@fields ||= @catalog.metafield_group(@data['fields']))[name]
      def to_s = @handle
    end

    # images, metaobjects and other objects that are asked for a member by handle.
    class Lookup < Liquid::Drop
      include Enumerable

      def initialize(all = -> { [] }, &find)
        super()
        @all = all
        @find = find
      end

      def liquid_method_missing(handle) = @find.call(handle.to_s)
      def each(&) = @all.call.each(&)
      def size = @all.call.size
    end

    class Image < Resource
      DEFAULTS = { 'width' => 1200, 'height' => 1200, 'alt' => nil, 'position' => nil, 'variants' => [],
                   'attached_to_variant?' => false, 'presentation' => { 'focal_point' => { 'x' => '50', 'y' => '50' } } }.freeze

      def initialize(data, catalog) = super('image', data, catalog)
      def aspect_ratio = (@data['width'].to_f / @data['height']).round(3)
      def media_type = 'image'
      def preview_image = self
      def to_s = @data['src'].to_s

      private

      def as_json
        size = { 'aspect_ratio' => aspect_ratio, 'height' => @data['height'], 'width' => @data['width'],
                 'src' => @catalog.file_url(@data['src']) }
        { 'alt' => @data['alt'], 'id' => @data['id'], 'position' => @data['position'], 'preview_image' => size,
          'media_type' => 'image' }.merge(size)
      end
    end

    # A video, 3D model or external video. preview_image is an image.
    class Media < Resource
      def initialize(data, catalog) = super(data['media_type'] == 'external_video' ? 'external_video' : data['media_type'], data, catalog)
      def preview_image = @preview_image ||= @data['preview_image'] && Image.new(@data['preview_image'], @catalog)
      def media_type = @data['media_type']

      private

      def as_json = @data.merge('preview_image' => preview_image && JSON.parse(preview_image.to_json))
    end

    # Compares equal to its name, because themes treat option values as text too.
    class OptionValue < Resource
      attr_reader :name

      def initialize(product, position, name, catalog)
        super('product_option_value', { 'id' => StoreData.id_for("#{product.handle}/#{position}/#{name}"), 'product_url' => nil }, catalog)
        @product = product
        @position = position
        @name = name
      end

      def selected = @product.selected_or_first_available_variant&.options&.at(@position) == @name
      def available = @product.variants.any? { |variant| variant.options[@position] == @name && variant.available }

      # The variant that this value leads to when the other options stay as they are.
      def variant
        wanted = @product.selected_or_first_available_variant.options.dup
        wanted[@position] = @name
        @product.variants.find { |variant| variant.options == wanted }
      end

      def swatch = @swatch ||= @catalog.swatch(@product.swatches[@name])
      def to_s = @name
      alias to_str to_s
      def ==(other) = other.to_s == @name
      alias eql? ==
      def hash = @name.hash

      private

      def as_json = @name
    end

    class ProductOption < Resource
      attr_reader :name, :values

      def initialize(product, position, name, catalog)
        super('product_option', { 'position' => position + 1 }, catalog)
        @product = product
        @index = position
        @name = name
        @values = product.variants.map { |variant| variant.options[position] }.uniq.map { |value| OptionValue.new(product, position, value, catalog) }
      end

      def selected_value = @product.selected_or_first_available_variant&.options&.at(@index)
      def to_s = @name

      private

      def as_json = { 'name' => @name, 'position' => @index + 1, 'values' => @values.map(&:name) }
    end

    class Variant < Resource
      DEFAULTS = {
        'compare_at_price' => nil, 'sku' => '', 'barcode' => nil, 'weight' => 0, 'weight_unit' => 'kg', 'requires_shipping' => true,
        'taxable' => true, 'inventory_quantity' => 0, 'inventory_management' => nil, 'inventory_policy' => 'deny', 'incoming' => false,
        'next_incoming_date' => nil, 'unit_price' => nil, 'unit_price_measurement' => nil, 'store_availabilities' => [],
        'quantity_rule' => { 'min' => 1, 'max' => nil, 'increment' => 1 }.freeze, 'quantity_price_breaks' => [],
        'quantity_price_breaks_configured?' => false, 'requires_selling_plan' => false
      }.freeze

      attr_reader :product

      def initialize(data, product, catalog)
        super('variant', data, catalog)
        @product = product
      end

      def options = @data['options']
      def option1 = options[0]
      def option2 = options[1]
      def option3 = options[2]
      def available = @data['available']
      def price = @data['price']
      def url = "#{@product.url}?variant=#{@data['id']}"
      def selected = @product.selected_variant == self
      def matched = selected
      def options_with_values = @product.options.zip(options).map { |name, value| { 'name' => name, 'value' => value } }
      def weight_in_unit = @data['weight'].to_f / { 'g' => 1, 'kg' => 1000, 'oz' => 28.349523125, 'lb' => 453.59237 }.fetch(@data['weight_unit'], 1)
      def image = @product.images.find { |image| image['src'] == @data['image'] }
      alias featured_image image
      alias featured_media image

      # The plans that the variant is sold with: all of the product's, unless its data lists some.
      def selling_plan_allocations
        @selling_plan_allocations ||= begin
          offered = @data['selling_plan_allocations']&.map { |allocation| allocation['selling_plan_id'] }
          plans = @product.selling_plan_groups.flat_map(&:selling_plans)
          plans.select { |plan| offered.nil? || offered.include?(plan['id']) }.map { |plan| SellingPlanAllocation.new(plan, self, @catalog) }
        end
      end

      def selling_plan_allocation(id) = selling_plan_allocations.find { |allocation| allocation.selling_plan['id'].to_s == id.to_s }
      def selected_selling_plan_allocation = @product.selected_selling_plan&.then { |plan| selling_plan_allocation(plan['id']) }

      private

      def as_json
        simple = @product.has_only_default_variant
        @data.merge('selling_plan_allocations' => selling_plan_allocations)
             .slice('id', 'title', 'sku', 'requires_shipping', 'taxable', 'available', 'options', 'price', 'weight', 'compare_at_price',
                    'inventory_management', 'barcode', 'requires_selling_plan', 'selling_plan_allocations', 'quantity_rule')
             .merge('option1' => option1, 'option2' => option2, 'option3' => option3, 'featured_image' => image && JSON.parse(image.to_json),
                    'name' => simple ? @product.title : "#{@product.title} - #{@data['title']}", 'public_title' => (@data['title'] unless simple))
      end
    end

    class Product < Resource
      DEFAULTS = {
        'vendor' => '', 'type' => '', 'description' => '', 'tags' => [], 'template_suffix' => nil, 'category' => nil,
        'published_at' => '2024-01-01T00:00:00Z', 'created_at' => '2024-01-01T00:00:00Z', 'gift_card?' => false,
        'quantity_price_breaks_configured?' => false, 'requires_selling_plan' => false
      }.freeze

      def initialize(data, catalog) = super('product', data, catalog)
      def title = @data['title']
      def handle = @data['handle']
      def url = url_for("/products/#{handle}")
      def content = @data['description']
      def options = @data['options']
      def options_with_values = @options_with_values ||= options.each_with_index.map { |name, index| ProductOption.new(self, index, name, @catalog) }
      def options_by_name = options_with_values.to_h { |option| [option.name.downcase, option] }
      def variants = @variants ||= @data['variants'].map { |variant| Variant.new(variant, self, @catalog) }
      def variants_count = variants.size
      def has_only_default_variant = options == ['Title'] && variants.size == 1
      def available = variants.any?(&:available)
      def images = @images ||= @data['images'].each_with_index.map { |image, i| Image.new({ 'position' => i + 1 }.merge(image), @catalog) }
      def media = @media ||= images + (@data['media'] || []).map { |media| Media.new(media, @catalog) }
      def featured_image = images.first
      def featured_media = media.first
      def price = prices.min
      alias price_min price
      def price_max = prices.max
      def price_varies = price_min != price_max
      def compare_at_price = compare_prices.min
      def compare_at_price_min = compare_prices.min || 0
      def compare_at_price_max = compare_prices.max || 0
      def compare_at_price_varies = compare_prices.uniq.size > 1
      def first_available_variant = variants.find(&:available)
      def selected_variant = @catalog.selected_variant(self)
      def selected_or_first_available_variant = selected_variant || first_available_variant || variants.first
      def collections = @catalog.collections.select { |collection| collection.include?(handle) }
      def swatches = @data['swatches'] || {}
      def selling_plan_groups = @selling_plan_groups ||= (@data['selling_plan_groups'] || []).map { |group| SellingPlanGroup.new(group, self, @catalog) }
      def selected_selling_plan = @catalog.selected_selling_plan(self)
      def selected_selling_plan_allocation = selected_variant&.selected_selling_plan_allocation

      def selected_or_first_available_selling_plan_allocation
        selected_selling_plan_allocation || (first_available_variant || variants.first).selling_plan_allocations.first
      end

      # The body of /products/<handle>.js. In Liquid, `product | json` differs in options, url and content.
      def ajax_json = as_json.except('content').merge('options' => options_with_values.map { |o| JSON.parse(o.to_json) }, 'url' => url)

      private

      def prices = variants.map(&:price)
      def compare_prices = variants.filter_map { |variant| variant['compare_at_price'] }

      def as_json
        names = %w[id title handle description published_at created_at vendor type tags price price_min price_max available price_varies
                   compare_at_price compare_at_price_min compare_at_price_max compare_at_price_varies options content]
        names.to_h { |name| [name, self[name]] }.merge(
          'variants' => variants, 'images' => images.map { |image| @catalog.file_url(image['src']) },
          'featured_image' => featured_image && @catalog.file_url(featured_image['src']), 'media' => media,
          'requires_selling_plan' => @data['requires_selling_plan'], 'selling_plan_groups' => selling_plan_groups
        )
      end
    end

    class SellingPlanGroup < Resource
      DEFAULTS = { 'app_id' => nil }.freeze

      def initialize(data, product, catalog)
        super('selling_plan_group', data, catalog)
        @product = product
      end

      def selling_plans = @selling_plans ||= @data['selling_plans'].map { |plan| SellingPlan.new(plan, @data['id'], @product, @catalog) }
      def selling_plan_selected = selling_plans.any?(&:selected)

      def options
        chosen = selling_plans.find(&:selected)&.[]('options') || []
        selling_plans.flat_map { |plan| plan['options'] }.group_by { |option| option['name'] }.each_with_index.map do |(name, options), index|
          { 'name' => name, 'position' => index + 1, 'values' => options.map { |option| option['value'] }.uniq,
            'selected_value' => chosen.find { |option| option['name'] == name }&.fetch('value') }
        end
      end

      private

      def as_json
        @data.slice('id', 'name', 'app_id').merge('options' => options.map { |option| option.except('selected_value') }, 'selling_plans' => selling_plans)
      end
    end

    class SellingPlan < Resource
      DEFAULTS = { 'description' => nil, 'recurring_deliveries' => true,
                   'checkout_charge' => { 'value_type' => 'percentage', 'value' => 100 }.freeze }.freeze

      attr_reader :group_id

      def initialize(data, group_id, product, catalog)
        super('selling_plan', data, catalog)
        @group_id = group_id
        @product = product
      end

      def selected = @product.selected_selling_plan == self

      private

      def as_json = @data.slice('id', 'name', 'description', 'options', 'recurring_deliveries', 'price_adjustments')
    end

    # What a variant costs with a plan. The first adjustment is the price of the first order.
    class SellingPlanAllocation < Resource
      attr_reader :selling_plan

      def initialize(plan, variant, catalog)
        super('selling_plan_allocation', {}, catalog)
        @selling_plan = plan
        @variant = variant
      end

      def selling_plan_group_id = @selling_plan.group_id
      def compare_at_price = @variant.price
      def price = price_adjustments.first&.fetch('price') || compare_at_price
      # shortcut: one delivery per order, because Liquid has no property for the number; add one to the data for prepaid plans
      alias per_delivery_price price
      def unit_price = @variant['unit_price'] && (@variant['unit_price'] * Rational(price, [compare_at_price, 1].max)).round
      def remaining_balance_charge_amount = price - checkout_charge_amount

      def price_adjustments
        @selling_plan['price_adjustments'].map { |adjustment| { 'position' => adjustment['position'], 'price' => adjusted(adjustment) } }
      end

      def checkout_charge_amount
        charge = @selling_plan['checkout_charge']
        charge['value_type'] == 'price' ? [charge['value'], price].min : @catalog.round_down(price * Rational(charge['value'].to_s) / 100)
      end

      # A cart's JSON holds the whole plan, and a product's only its id.
      def cart_json = as_json.except('selling_plan_id', 'selling_plan_group_id').merge('selling_plan' => @selling_plan)

      protected

      def identity = ['selling_plan_allocation', @variant['id'], @selling_plan['id']]

      private

      def adjusted(adjustment)
        value = adjustment['value']
        case adjustment['value_type']
        when 'percentage' then compare_at_price - @catalog.round_down(compare_at_price * Rational(value.to_s) / 100)
        when 'fixed_amount' then [compare_at_price - value, 0].max
        else value
        end
      end

      def as_json
        { 'price_adjustments' => price_adjustments, 'price' => price, 'compare_at_price' => compare_at_price, 'per_delivery_price' => per_delivery_price,
          'selling_plan_id' => @selling_plan['id'], 'selling_plan_group_id' => selling_plan_group_id }
      end
    end

    class Collection < Resource
      SORTS = { 'manual' => 'Featured', 'best-selling' => 'Best selling', 'title-ascending' => 'Alphabetically, A-Z',
                'title-descending' => 'Alphabetically, Z-A', 'price-ascending' => 'Price, low to high',
                'price-descending' => 'Price, high to low', 'created-ascending' => 'Date, old to new',
                'created-descending' => 'Date, new to old' }.freeze
      DEFAULTS = { 'description' => '', 'template_suffix' => nil, 'published_at' => '2024-01-01T00:00:00Z', 'current_vendor' => nil,
                   'current_type' => nil, 'default_sort_by' => 'manual' }.freeze

      # facets narrows and sorts the products when this is the collection of the current page.
      def initialize(data, catalog, facets: nil)
        super('collection', data, catalog)
        @facets = facets
      end

      def narrowed(facets) = Collection.new(@data, @catalog, facets: facets)
      def url = @data['url'] || url_for("/collections/#{@data['handle']}")
      def include?(handle) = @data['products'].nil? || @data['products'].include?(handle)

      # shortcut: without paginate Shopify stops at 50 products, this returns all; matters only for themes that forget to paginate
      def products = @products ||= @facets ? @facets.apply(all) : all
      def products_count = products.size
      def all_products_count = all.size
      def all_tags = all.flat_map { |product| product['tags'] }.uniq.sort
      def tags = products.flat_map { |product| product['tags'] }.uniq.sort
      def all_types = all.map { |product| product['type'] }.reject(&:empty?).uniq.sort
      def all_vendors = all.map { |product| product['vendor'] }.reject(&:empty?).uniq.sort
      def filters = @filters ||= @facets ? @facets.filters(all) : []
      def sort_by = @facets&.sort_by
      def sort_options = SORTS.map { |value, name| { 'name' => name, 'value' => value } }
      def image = @image ||= @data['image'] && Image.new(@data['image'], @catalog)
      def featured_image = image || all.first&.featured_image
      def next_product = neighbour(1)
      def previous_product = neighbour(-1)

      private

      def all = @all ||= @data['products'] ? @data['products'].filter_map { |handle| @catalog.product(handle) } : @catalog.products

      def neighbour(step)
        index = all.index(@catalog.page_object('product')) or return
        all[index + step] if (index + step).between?(0, all.size - 1)
      end
    end

    class Page < Resource
      DEFAULTS = { 'content' => '', 'author' => '', 'template_suffix' => nil, 'published_at' => '2024-01-01T00:00:00Z' }.freeze

      def initialize(data, catalog) = super('page', data, catalog)
      def url = url_for("/pages/#{@data['handle']}")
    end

    class Article < Resource
      DEFAULTS = { 'content' => '', 'excerpt' => '', 'author' => '', 'tags' => [], 'template_suffix' => nil, 'moderated?' => false,
                   'comments_enabled?' => true, 'published_at' => '2024-01-01T00:00:00Z', 'created_at' => '2024-01-01T00:00:00Z',
                   'updated_at' => '2024-01-01T00:00:00Z' }.freeze

      def initialize(data, blog, catalog)
        super('article', data, catalog)
        @blog = blog
      end

      def handle = "#{@blog['handle']}/#{@data['handle']}"
      def url = "#{@blog.url}/#{@data['handle']}"
      def comment_post_url = "#{url}/comments"
      def comments = @comments ||= (@data['comments'] || []).map { |comment| Resource.new('comment', comment, @catalog) }
      def comments_count = comments.size
      def excerpt_or_content = @data['excerpt'].empty? ? @data['content'] : @data['excerpt']
      def image = @image ||= @data['image'] && Image.new(@data['image'], @catalog)
      def user = @user ||= Resource.new('user', { 'name' => @data['author'], 'first_name' => @data['author'], 'last_name' => '' }, @catalog)
    end

    class Blog < Resource
      DEFAULTS = { 'template_suffix' => nil, 'comments_enabled?' => true, 'moderated?' => false }.freeze

      def initialize(data, catalog, tags: [])
        super('blog', data, catalog)
        @tags = tags
      end

      def url = url_for("/blogs/#{@data['handle']}")
      def all = @all ||= @data['articles'].map { |article| Article.new(article, self, @catalog) }
      def articles = @articles ||= all.select { |article| (@tags - article['tags'].map { |tag| @catalog.handleize(tag) }).empty? }
      def articles_count = all.size
      def all_tags = all.flat_map { |article| article['tags'] }.uniq.sort
      def tags = articles.flat_map { |article| article['tags'] }.uniq.sort
      def next_article = neighbour(1)
      def previous_article = neighbour(-1)

      private

      def neighbour(step)
        index = all.index(@catalog.page_object('article')) or return
        all[index + step] if (index + step).between?(0, all.size - 1)
      end
    end

    class Link < Resource
      TYPES = { %r{\A/\z} => 'frontpage_link', %r{\A/products/} => 'product_link', %r{\A/collections/} => 'collection_link',
                %r{\A/collections/?\z} => 'collections_link', %r{\A/pages/} => 'page_link', %r{\A/blogs/[^/]+/.} => 'article_link',
                %r{\A/blogs/} => 'blog_link', %r{\A/search} => 'search_link', %r{\A/policies/} => 'policy_link' }.freeze

      def initialize(data, catalog) = super('link', { 'data_sharing_opt_out_icon' => nil }.merge(data), catalog)
      def title = @data['title']
      def handle = @catalog.handleize(title)
      def url = @data['url'].to_s.start_with?('/') ? url_for(@data['url']) : @data['url']
      def links = @links ||= (@data['links'] || []).map { |link| Link.new(link, @catalog) }
      def levels = links.empty? ? 0 : links.map(&:levels).max + 1
      def current = path == @catalog.path
      def active = current || (path != url_for('/') && @catalog.path.start_with?("#{path}/"))
      def child_current = links.any? { |link| link.current || link.child_current }
      def child_active = links.any? { |link| link.active || link.child_active }
      def type = TYPES.find { |pattern, _| @data['url'].to_s.match?(pattern) }&.last || 'http_link'
      def object = @catalog.resolve_url(@data['url'].to_s)

      protected

      def identity = ['link', title, @data['url']]

      private

      def path = url.to_s.split(/[?#]/).first
    end

    class Linklist < Resource
      def initialize(data, catalog) = super('linklist', data, catalog)
      def links = @links ||= (@data['links'] || []).map { |link| Link.new(link, @catalog) }
      def levels = links.empty? ? 0 : links.map(&:levels).max + 1
    end

    class Address < Resource
      FIELDS = %w[first_name last_name company address1 address2 city province province_code zip country country_code phone].freeze
      DEFAULTS = FIELDS.to_h { |name| [name, nil] }.freeze

      def initialize(data, catalog) = super('address', data, catalog)
      def name = @data.values_at('first_name', 'last_name').compact.join(' ')
      def street = @data.values_at('address1', 'address2').reject { |line| line.to_s.empty? }.join(', ')
      def summary = [name, street, *@data.values_at('city', 'province', 'country')].reject { |part| part.to_s.empty? }.join(', ')
      def url = url_for("/account/addresses/#{@data['id']}")
      def to_s = summary

      private

      def as_json = @data
    end

    # A line of the cart or of an order.
    class LineItem < Resource
      DEFAULTS = {
        'discount_allocations' => [], 'line_level_discount_allocations' => [], 'line_level_total_discount' => 0, 'total_discount' => 0,
        'discounts' => [], 'tax_lines' => [], 'fulfillment' => nil, 'fulfillment_service' => 'manual', 'successfully_fulfilled_quantity' => 0,
        'unit_price' => nil, 'unit_price_measurement' => nil, 'item_components' => [], 'message' => nil,
        'instructions' => { 'can_remove' => true, 'can_update_quantity' => true }.freeze, 'parent_relationship' => nil,
        'error_message' => nil, 'properties' => {}
      }.freeze

      attr_reader :variant

      # line has variant_id, quantity, properties and the id of its selling_plan. An order's line may also hold a title and a price of its own.
      def initialize(line, catalog)
        super('line_item', line, catalog)
        @variant = catalog.variant(line['variant_id'])
      end

      def product = @variant&.product
      def id = @data['id'] || @data['variant_id']
      def product_id = product && product['id']
      def quantity = @data['quantity'] || 1
      def title = @data['title'] || (product.has_only_default_variant ? product.title : "#{product.title} - #{@variant['title']}")
      def selling_plan_allocation = @data['selling_plan_allocation'] || plan_allocation
      def price = @data['price'] || (plan_allocation || @variant).price
      alias original_price price
      alias final_price price
      def line_price = price * quantity
      alias original_line_price line_price
      alias final_line_price line_price
      def grams = @variant ? @variant['weight'] : 0
      def sku = @variant && @variant['sku']
      def vendor = product && product['vendor']
      def taxable = @variant ? @variant['taxable'] : true
      def requires_shipping = @variant ? @variant['requires_shipping'] : true
      def gift_card = product ? product['gift_card?'] : false
      def url = @data['selling_plan'] ? @variant&.url&.sub('?', "?selling_plan=#{@data['selling_plan']}&") : @variant&.url
      def url_to_remove = url_for("/cart/change?id=#{key}&quantity=0")
      def image = @variant && (@variant.image || product.featured_image)
      def options_with_values = @variant ? @variant.options_with_values : []
      def key = @data['key'] || id.to_s

      private

      def plan_allocation = @data['selling_plan'] && @variant&.selling_plan_allocation(@data['selling_plan'])
      def per_item(amount) = quantity.zero? ? amount : (amount.to_f / quantity).round

      def as_json
        {
          'id' => id, 'properties' => @data['properties'], 'quantity' => quantity, 'variant_id' => @data['variant_id'], 'key' => key,
          'title' => title, 'price' => price, 'original_price' => price, 'presentment_price' => price / 100.0,
          'discounted_price' => per_item(line_price),
          'line_price' => line_price, 'original_line_price' => original_line_price, 'total_discount' => self['total_discount'],
          'discounts' => self['discounts'].map { |discount| discount.slice('amount', 'title') }, 'sku' => sku,
          'grams' => grams, 'vendor' => vendor, 'taxable' => taxable, 'product_id' => product_id,
          'product_has_only_default_variant' => product.has_only_default_variant, 'gift_card' => gift_card, 'final_price' => final_price,
          'final_line_price' => final_line_price, 'url' => url, 'featured_image' => featured_image,
          'image' => image && @catalog.file_url(image['src']), 'handle' => product.handle, 'requires_shipping' => requires_shipping,
          'product_type' => product['type'], 'product_title' => product.title, 'product_description' => product['description'],
          'variant_title' => (@variant['title'] unless product.has_only_default_variant), 'variant_options' => @variant.options,
          'options_with_values' => options_with_values, 'line_level_discount_allocations' => self['line_level_discount_allocations'],
          'line_level_total_discount' => self['line_level_total_discount'], 'quantity_rule' => @variant['quantity_rule'], 'has_components' => false
        }.merge(plan_allocation ? { 'selling_plan_allocation' => plan_allocation.cart_json } : {})
      end

      def featured_image
        image && { 'aspect_ratio' => image.aspect_ratio, 'alt' => image['alt'], 'height' => image['height'],
                   'url' => @catalog.file_url(image['src']), 'width' => image['width'] }
      end

      protected

      def identity = ['line_item', key]
    end

    # A line of the cart, with the discounts that DiscountApplication#apply gives it.
    # line_price and total_discount count all of them, as in the Ajax API's example. final_price counts those of the line itself.
    class CartLine < LineItem
      def discount_allocations = @discount_allocations ||= []
      def line_level_discount_allocations = discount_allocations.reject { |allocation| allocation.discount_application.cart_level? }
      def discounts = discount_allocations.map { |allocation| allocation.discount_application.discount(allocation.amount) }
      def total_discount = discount_allocations.sum(&:amount)
      def line_level_total_discount = line_level_discount_allocations.sum(&:amount)
      def original_line_price = price * quantity
      def line_price = original_line_price - total_discount
      def final_line_price = original_line_price - line_level_total_discount
      def final_price = line_level_total_discount.zero? ? price : per_item(final_line_price)

      def message
        titles = discount_allocations.map { |allocation| allocation.discount_application['title'] }
        titles.size > 1 ? "#{titles.size} discounts applied" : titles.first
      end
    end

    class DiscountAllocation < Resource
      attr_reader :discount_application, :amount

      def initialize(application, amount, catalog)
        super('discount_allocation', {}, catalog)
        @discount_application = application
        @amount = amount
      end

      protected

      def identity = [@discount_application, @amount]

      private

      def as_json = { 'amount' => @amount, 'discount_application' => @discount_application }
    end

    # An entry of discounts.json. With products it applies to their lines, and without to the whole cart.
    class DiscountApplication < Resource
      attr_reader :total_allocated_amount

      def initialize(data, catalog)
        super('discount_application', { 'type' => data['code'] ? 'discount_code' : 'automatic', 'title' => data['code'] || data['title'],
                                        'value_type' => data['value_type'], 'value' => data['value'], 'target_type' => 'line_item',
                                        'target_selection' => data['products'] ? 'entitled' : 'all' }, catalog)
        @handles = data['products']
        @total_allocated_amount = 0
      end

      def cart_level? = @handles.nil?

      # Takes the discount off what earlier discounts have left of the lines.
      def apply(items)
        return allocate(items) if cart_level?

        items = items.select { |item| @handles.include?(item.product.handle) }
        percentage? ? items.each { |item| allocate([item]) } : allocate(items)
      end

      # The deprecated discount object.
      def discount(amount)
        title = @data['title']
        { 'title' => title, 'code' => title, 'amount' => amount, 'total_amount' => amount, 'savings' => -amount, 'total_savings' => -amount,
          'type' => percentage? ? 'PercentageDiscount' : 'FixedAmountDiscount' }
      end

      protected

      def identity = @data.values_at('type', 'title')

      private

      def percentage? = @data['value_type'] == 'percentage'

      # Splits the amount in proportion to the prices, so that the parts add up to it.
      def allocate(items)
        prices = items.map(&:line_price)
        sum = prices.sum
        return unless sum.positive?

        total = percentage? ? @catalog.round_down(sum * Rational(@data['value'].to_s) / 100) : [@data['value'], sum].min
        reached = given = 0
        items.zip(prices) do |item, price|
          reached += price
          amount = @catalog.round_down(Rational(total * reached, sum)) - given
          next unless amount.positive?

          given += amount
          item.discount_allocations << DiscountAllocation.new(self, amount, @catalog)
          @total_allocated_amount += amount
        end
      end

      def as_json
        { 'type' => @data['type'], 'key' => StoreData.id_for(@data['title']).to_s, 'title' => @data['title'], 'description' => nil,
          'value' => (percentage? ? @data['value'].to_f : @data['value'] / 100.0).to_s, 'value_type' => @data['value_type'],
          'allocation_method' => 'across', 'target_selection' => @data['target_selection'], 'target_type' => @data['target_type'],
          'total_allocated_amount' => @total_allocated_amount }
      end
    end

    class CartDrop < Resource
      DEFAULTS = { 'duties_included' => false, 'taxes_included' => false }.freeze

      def initialize(cart, catalog)
        super('cart', {}, catalog)
        @cart = cart
      end

      def items = @items ||= @cart.lines.map { |line| CartLine.new(line, @catalog) }.tap { |items| @discount_applications = discount(items) }

      def discount_applications
        items
        @discount_applications
      end

      def cart_level_discount_applications = discount_applications.select(&:cart_level?)
      def discounts = discount_applications.map { |application| application.discount(application.total_allocated_amount) }
      def total_discount = items.sum(&:total_discount)
      def item_count = items.sum(&:quantity)
      def empty? = items.empty?
      def note = @cart.note
      def attributes = @cart.attributes
      def total_price = items.sum(&:line_price)
      def original_total_price = items.sum(&:original_line_price)
      def items_subtotal_price = items.sum(&:final_line_price)

      # nil without selling plans, which are the only reason to pay less than the total at checkout.
      def checkout_charge_amount
        later = items.filter_map { |item| item.selling_plan_allocation&.remaining_balance_charge_amount&.*(item.quantity) }
        [total_price - later.sum, 0].max unless later.empty?
      end

      def total_weight = items.sum { |item| item.grams * item.quantity }
      def requires_shipping = items.any?(&:requires_shipping)
      def currency = @catalog.shop['currency_object']
      def to_s = 'cart'

      private

      # Discounts of lines come before those of the cart. The ones that take nothing off are left out.
      def discount(items)
        usable = @catalog.data['discounts'].select { |data| data['code'].nil? || @cart.discount_codes.any? { |code| code.casecmp?(data['code']) } }
        applications = usable.map { |data| DiscountApplication.new(data, @catalog) }.partition { |application| !application.cart_level? }.flatten
        applications.each { |application| application.apply(items) }.select { |application| application.total_allocated_amount.positive? }
      end

      # applicable is not in the reference, but Shopify's Horizon theme reads it.
      def discount_codes
        applied = discount_applications.select { |application| application['type'] == 'discount_code' }
        @cart.discount_codes.map { |code| { 'code' => code, 'applicable' => applied.any? { |application| application['title'].casecmp?(code) } } }
      end

      def as_json
        { 'token' => @cart.token, 'note' => note, 'attributes' => attributes, 'original_total_price' => original_total_price,
          'total_price' => total_price, 'total_discount' => total_discount, 'total_weight' => total_weight, 'item_count' => item_count, 'items' => items,
          'requires_shipping' => requires_shipping, 'currency' => currency['iso_code'], 'items_subtotal_price' => items_subtotal_price,
          'cart_level_discount_applications' => cart_level_discount_applications, 'discount_codes' => discount_codes }
      end
    end

    class Order < Resource
      DEFAULTS = {
        'discounts' => [], 'attributes' => {}, 'cancel_reason' => nil, 'cancel_reason_label' => nil, 'cancelled' => false,
        'cancelled_at' => nil, 'cart_level_discount_applications' => [], 'discount_applications' => [], 'total_duties' => nil,
        'total_discounts' => 0, 'tax_price' => 0, 'total_refunded_amount' => 0, 'financial_status' => 'paid',
        'financial_status_label' => 'Paid', 'fulfillment_status' => 'unfulfilled', 'fulfillment_status_label' => 'Unfulfilled',
        'note' => nil, 'phone' => nil, 'tags' => [], 'tax_lines' => [], 'transactions' => [], 'shipping_methods' => [],
        'shipping_price' => 0, 'pickup_in_store?' => false, 'confirmation_number' => nil
      }.freeze

      def initialize(data, customer, catalog)
        super('order', data, catalog)
        @customer = customer
      end

      attr_reader :customer

      def token = @data['token'] || @data['id'].to_s
      def customer_url = url_for("/account/orders/#{token}")
      alias order_status_url customer_url
      alias customer_order_url customer_url
      def email = @data['email'] || @customer['email']
      def line_items = @line_items ||= (@data['line_items'] || []).map { |line| LineItem.new(line, @catalog) }
      alias subtotal_line_items line_items
      def item_count = line_items.sum(&:quantity)
      def line_items_subtotal_price = line_items.sum(&:line_price)
      alias subtotal_price line_items_subtotal_price
      def total_price = @data['total_price'] || (line_items_subtotal_price + @data['shipping_price'] + @data['tax_price'])
      alias total_net_amount total_price
      def shipping_address = @data['shipping_address'] ? Address.new(@data['shipping_address'], @catalog) : @customer.default_address
      def billing_address = @data['billing_address'] ? Address.new(@data['billing_address'], @catalog) : shipping_address
    end

    class Customer < Resource
      DEFAULTS = { 'phone' => nil, 'has_account' => true, 'accepts_marketing' => false, 'tags' => [], 'tax_exempt' => false,
                   'payment_methods' => [], 'b2b?' => false, 'company_available_locations' => [], 'company_available_locations_count' => 0,
                   'current_location' => nil, 'current_company' => nil, 'has_avatar?' => false, 'store_credit_account' => nil }.freeze

      def initialize(data, catalog) = super('customer', data.except('password'), catalog)
      def name = @data.values_at('first_name', 'last_name').compact.join(' ')
      def orders = @orders ||= (@data['orders'] || []).map { |order| Order.new(order, self, @catalog) }
      def orders_count = orders.size
      def last_order = orders.first
      def total_spent = orders.reject { |order| order['cancelled'] }.sum(&:total_price)
      def addresses = @addresses ||= (@data['addresses'] || []).map { |address| Address.new(address, @catalog) }
      def addresses_count = addresses.size
      def default_address = addresses.find { |address| address['default'] } || addresses.first
      def to_s = name
    end
  end
end

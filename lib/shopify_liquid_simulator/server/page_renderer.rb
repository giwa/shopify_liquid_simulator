# frozen_string_literal: true

require 'json'
require 'zlib'

module ShopifyLiquidSimulator
  class Server
    # `template`, which themes compare with text such as 'product.alternate'.
    class TemplateDrop < Resource
      def initialize(name, suffix, catalog)
        directory, base = name.include?('/') ? name.split('/') : [nil, name]
        super('template', { 'name' => base, 'suffix' => suffix, 'directory' => directory }, catalog)
        @text = [name, suffix].compact.join('.')
      end

      def to_s = @text
      alias to_str to_s
      def ==(other) = other.to_s == @text
      def include?(text) = @text.include?(text.to_s)
    end

    # A section or block. saved is its entry in a JSON template, section group or settings_data.json.
    class Container < Resource
      attr_reader :saved, :schema, :closest, :settings

      def initialize(object, data, page, catalog, saved:, schema:, closest:)
        super(object, data, catalog)
        @page = page
        @saved = saved
        @schema = schema
        @settings = page.resolve_settings(schema['settings'], saved['settings'], closest, object == 'block' ? data['section'] : self)
        @closest = closest.merge(resources)
      end

      def blocks = @blocks ||= @page.blocks_of(self)

      private

      def resources
        (@schema['settings'] || []).select { |setting| Settings::RESOURCES.include?(setting['type']) && @settings[setting['id']] }
                                   .to_h { |setting| [setting['type'], @settings[setting['id']]] }
      end
    end

    # Renders one page: the template, its sections and blocks, and the layout.
    class PageRenderer
      # Objects that exist only on Shopify. Asking for them is reported.
      NOT_SIMULATED = %w[additional_checkout_buttons checkout content_for_additional_checkout_buttons robots scripts].freeze

      class Globals < Hash
        def initialize(catalog)
          super()
          @catalog = catalog
        end

        def [](name)
          @catalog.missing(name) if NOT_SIMULATED.include?(name)
          super
        end
      end

      # The objects of the section or block that is being rendered. The copies
      # under container survive a paginate tag, which puts a page of `section` in its place.
      class Place < Hash
        attr_reader :container, :section

        def initialize(section, block, closest)
          super()
          merge!('section' => section, 'block' => block, 'closest' => closest)
          @section = section
          @container = block || section
        end
      end

      attr_reader :status, :catalog, :template

      # template is a name such as 'product' or 'customers/login'. objects are its page objects.
      def initialize(theme, environment, catalog, template, title: nil, objects: {}, suffix: nil, page_type: template, status: 200, extra: {})
        @theme = theme
        @environment = environment
        @catalog = catalog
        @status = status
        @file = theme.template(template, suffix)
        @template = TemplateDrop.new(template, (suffix if @file&.include?(".#{suffix}.")), catalog)
        @settings = Settings.new(theme, catalog, environment)
        @page_type = page_type
        @block_count = 0
        catalog.page_objects.merge!(objects)
        @globals = globals(title, objects.merge(extra))
        @registers = registers
      end

      def exist? = !@file.nil?

      def html
        content = body
        layout = @registers.static[:layout]
        layout = @theme.json(@file)['layout'] if layout.nil? && json?
        layout = @page_type == 'password' && @theme.exist?('layout/password.liquid') ? 'password' : 'theme' if layout.nil?
        return content unless layout

        @globals['content_for_layout'] = content
        render("layout/#{layout}.liquid")
      end

      # Plain content in the theme's layout, for pages that no template exists for.
      def html_around(content)
        @globals['content_for_layout'] = content
        render('layout/theme.liquid')
      end

      # The section with this id on this page, or nil. https://shopify.dev/docs/api/ajax/section-rendering
      def section_html(id)
        prefix, key = id.split('__', 2)
        if key && json? && prefix == template_prefix
          json_sections(@theme.json(@file), prefix, 'template').find { |found, _| found == key }&.last&.call
        elsif key
          group = @theme.section_groups.find { |name| prefix == group_prefix(name) } or return
          group_sections(group).find { |found, _| found == key }&.last&.call
        elsif @theme.exist?("sections/#{id}.liquid")
          static_section(id)
        end
      end

      def static_section(name)
        saved = @theme.settings_data.dig('sections', name)
        section(name, (saved || {}).merge('type' => name), location: 'static', defaults: saved.nil?)
      end

      def section_group(name)
        return error("Could not find section group sections/#{name}.json") unless @theme.exist?("sections/#{name}.json")

        group_sections(name).map { |_, html| html.call }.join
      end

      def child_blocks(context, params)
        container = container_in(context)
        closest = container.closest.merge(closest_in(params))
        blocks = closest == container.closest ? container.blocks : blocks_of(container, closest)
        blocks.map { |block| theme_block(block, container_section(context)) }.join
      end

      def static_block(context, params)
        container = container_in(context)
        type, id = params.values_at('type', 'id')
        saved = (container.saved['blocks'] || {})[id] || {}
        return '' if saved['disabled']

        section = container_section(context)
        block = build_block(id, saved.merge('type' => type), section, container.closest.merge(closest_in(params)))
        theme_block(block, section, params.reject { |name, _| %w[type id].include?(name) || name.start_with?('closest.') })
      end

      # {% block %} in a layout or template: parameters fill the settings of the same name.
      def template_block(_context, type, params, content)
        block = build_block("#{type}-#{@block_count += 1}", { 'type' => type }, nil, page_closest)
        block.settings.merge!(params.slice(*block.settings.keys))
        theme_block(block, nil, params.merge('content' => content))
      end

      def blocks_of(container, closest = container.closest)
        saved = container.saved
        section = container['section'] || container
        (saved['block_order'] || saved['blocks']&.keys || []).filter_map do |id|
          block = saved['blocks'][id]
          build_block(id, block, section, closest) unless block.nil? || block['disabled'] || block['static']
        end
      end

      def resolve_settings(schema, saved, closest, section)
        @settings.resolve(schema || [], saved || {}, context(Place.new(section, nil, closest)))
      end

      # The content of assets/name, or of assets/name.liquid once rendered.
      def asset(name)
        return @theme.read("assets/#{name}") if @theme.exist?("assets/#{name}")

        render("assets/#{name}.liquid") if @theme.exist?("assets/#{name}.liquid")
      end

      private

      def json? = @file.to_s.end_with?('.json')

      def body
        return render(@file) unless json?

        data = @theme.json(@file)
        wrap(data['wrapper'], json_sections(data, template_prefix, 'template').map { |_, html| html.call }.join)
      end

      # Numbers as Shopify's ids have, but the same on every run.
      def template_prefix = "template--#{Zlib.crc32(@file)}"
      def group_prefix(name) = "sections--#{Zlib.crc32(name)}"

      def group_sections(name)
        data = @theme.json("sections/#{name}.json")
        json_sections(data, group_prefix(name), data['type'], " shopify-section-group-#{name}")
      end

      # [[key, -> { html }], ...] in order
      def json_sections(data, prefix, location, css = '')
        keys = (data['order'] || []).reject { |key| data.dig('sections', key).nil? || data.dig('sections', key, 'disabled') }
        keys.each_with_index.map do |key, index|
          [key, -> { section("#{prefix}__#{key}", data['sections'][key], location: location, index: index + 1, css: css) }]
        end
      end

      def section(id, saved, location:, index: nil, css: '', defaults: false)
        type = saved['type'].to_s
        return app_block(type) if type.start_with?('shopify://')

        file = "sections/#{type}.liquid"
        return error("Could not find section #{file}") unless @theme.exist?(file)

        schema = @theme.schema(file)
        saved = saved.merge(schema_default(schema)) if defaults
        data = { 'id' => id, 'index' => index, 'index0' => index && (index - 1), 'location' => location }
        section = Container.new('section', data, self, @catalog, saved: saved, schema: schema, closest: page_closest)
        html = with_section_texts(type, schema) { render(file, Place.new(section, nil, section.closest)) }
        style = "<style data-shopify>#shopify-section-#{id} {#{Array(saved['custom_css']).join("\n")}}</style>" if saved['custom_css']
        classes = "shopify-section#{css}#{" #{schema['class']}" if schema['class']}"
        tag = schema['tag'] || 'div'
        %(<#{tag} id="shopify-section-#{id}" class="#{classes}">#{style}#{html}</#{tag}>)
      rescue Liquid::Error => e
        error(e)
      end

      # A section that nobody has saved yet starts with the `default` of its schema.
      def schema_default(schema)
        default = schema['default'] || {}
        blocks = (default['blocks'] || []).each_with_index.to_h { |block, index| ["default-#{index + 1}", block] }
        { 'settings' => default['settings'] || {}, 'blocks' => blocks }
      end

      def build_block(id, saved, section, closest)
        type = saved['type']
        schema = (section&.schema || {}).fetch('blocks', []).find { |block| block['type'] == type && (block.key?('name') || block.key?('settings')) }
        schema ||= @theme.exist?("blocks/#{type}.liquid") ? @theme.schema("blocks/#{type}.liquid") : {}
        data = { 'id' => id, 'type' => type, 'name' => saved['name'] || schema['name'], 'shopify_attributes' => '', 'section' => section }
        Container.new('block', data, self, @catalog, saved: saved, schema: schema, closest: closest)
      end

      def theme_block(block, section, variables = {})
        type = block['type']
        return app_block(type) if type.start_with?('shopify://')

        file = "blocks/#{type}.liquid"
        return error("Could not find block #{file}") unless @theme.exist?(file)

        html = render(file, Place.new(section, block, block.closest), variables)
        tag = block.schema.fetch('tag', 'div')
        return html if tag.nil?

        classes = ['shopify-block', block.schema['class']].compact.join(' ')
        %(<#{tag} id="shopify-block-#{block['id']}" class="#{classes}">#{html}</#{tag}>)
      rescue Liquid::Error => e
        error(e)
      end

      def app_block(type)
        @catalog.report('app block', type)
        "<!-- app block #{HTML.escape(type)} is not simulated -->"
      end

      def page_closest = @catalog.page_objects.slice(*Settings::RESOURCES)
      def closest_in(params) = params.select { |name, _| name.start_with?('closest.') }.transform_keys { |name| name.delete_prefix('closest.') }

      # The place that a tag stands in, also when it stands in a snippet.
      def place_of(context) = context.static_environments.first
      def container_section(context) = place_of(context).section

      def container_in(context)
        place = place_of(context)
        (place.container if place.is_a?(Place)) ||
          raise(Liquid::ArgumentError, 'content_for can only be used in a section or block')
      end

      def with_section_texts(type, schema)
        previous = @registers.static[:section_translations]
        texts = (schema['locales'] || {}).then { |locales| locales[@catalog.locale] || locales['en'] }
        @registers.static[:section_translations] = { 'sections' => { type => texts } } if texts
        yield
      ensure
        @registers.static[:section_translations] = previous
      end

      def context(objects = {}, variables = {})
        context = Liquid::Context.build(environment: @environment, static_environments: [objects, @globals], registers: @registers,
                                        outer_scope: variables)
        context.exception_renderer = ->(e) { error(e) }
        context
      end

      def render(file, objects = {}, variables = {})
        return error("Could not find #{file}") unless @theme.exist?(file)

        context = context(objects, variables)
        context.template_name = file
        @theme.liquid(file).root.render_to_output_buffer(context, +'')
      rescue Liquid::Error => e
        error(e)
      end

      def error(problem)
        cause = problem.cause if problem.is_a?(Liquid::InternalError)
        @catalog.report('error', [problem.to_s, cause && "#{cause.class}: #{cause.message} (#{cause.backtrace&.first})"].compact.join(' - '))
        problem.to_s.start_with?('Liquid') ? problem.to_s : "Liquid error: #{problem}"
      end

      # "div#id.class[attribute=value]"
      def wrap(selector, content)
        return content if selector.nil?

        tag = selector[/\A\w+/] || 'div'
        attributes = { 'id' => selector[/#([\w-]+)/, 1] }
        classes = selector.gsub(/\[[^\]]*\]/, '').scan(/\.([\w-]+)/).flatten
        attributes['class'] = classes.join(' ') unless classes.empty?
        attributes.merge!(selector.scan(/\[([\w-]+)=["']?([^"'\]]*)["']?\]/).to_h)
        "<#{tag}#{HTML.attributes(attributes)}>#{content}</#{tag}>"
      end

      def registers
        catalog = @catalog
        snippets = Object.new
        snippets.define_singleton_method(:read_template_file) do |name|
          raise Liquid::FileSystemError, "Could not find asset snippets/#{name}.liquid"
        end
        Liquid::Registers.new(
          page: self, unsupported: ->(kind, name) { catalog.report(kind, name) }, translations: @theme.translations(catalog.locale),
          locale: catalog.locale, query: catalog.request.query, path: catalog.path, root: catalog.request.root, form: catalog.request.session.take_form,
          cdn_host: catalog.request.host, asset_provider: ->(name) { asset(name) }, cached_partials: @theme, file_system: snippets
        )
      end

      def globals(title, objects)
        catalog = @catalog
        request = catalog.request
        list = ->(all, &find) { Lookup.new(all, &find) }
        lazy = {
          'shop' => -> { catalog.shop }, 'cart' => -> { catalog.cart }, 'customer' => -> { catalog.customer },
          'localization' => -> { catalog.localization }, 'settings' => -> { @settings.theme_settings },
          'all_products' => -> { list.call(-> { catalog.products }) { |handle| catalog.product(handle) } },
          'collections' => -> { list.call(-> { catalog.collections }) { |handle| catalog.collection(handle) } },
          'pages' => -> { list.call(-> { catalog.pages }) { |handle| catalog.page(handle) } },
          'blogs' => -> { list.call(-> { catalog.blogs }) { |handle| catalog.blog(handle) } },
          'articles' => -> { list.call(-> { catalog.articles }) { |handle| catalog.article(handle) } },
          'linklists' => -> { list.call(-> { catalog.data['menus'].map { |menu| catalog.linklist(menu['handle']) } }) { |h| catalog.linklist(h) } },
          'images' => -> { list.call { |name| catalog.image(name) if catalog.data['images'].key?(name) } },
          'metaobjects' => -> { catalog.metaobjects }, 'routes' => -> { routes }, 'closest' => -> { page_closest },
          'content_for_header' => -> { header }, 'content_for_index' => -> { index_sections },
          'country_option_tags' => -> { country_options }, 'all_country_option_tags' => -> { country_options }
        }
        page = objects.values.first
        described = page.is_a?(Resource) && %w[product collection].any? { |name| objects.key?(name) } ? page['description'].to_s : ''
        Globals.new(catalog).merge!(lazy).merge!(
          'request' => Resource.new('request', { 'design_mode' => false, 'visual_preview_mode' => false, 'page_type' => @page_type,
                                                 'host' => request.host, 'origin' => request.origin, 'path' => request.path,
                                                 'locale' => catalog.language }, catalog),
          'template' => @template, 'theme' => { 'id' => 1, 'name' => File.basename(@theme.root), 'role' => 'main' },
          'page_title' => title || catalog.data['shop']['name'], 'page_description' => described.gsub(/<[^>]+>/, ' ').strip[0, 320],
          'page_image' => page.is_a?(Resource) ? %w[featured_image image].lazy.filter_map { |name| page[name] if page.respond_to?(name) }.first : nil,
          'canonical_url' => "#{request.origin}#{request.path}", 'current_page' => [request.query['page'].to_i, 1].max,
          'handle' => (page['handle'] if page.is_a?(Resource)), 'current_tags' => request.tags,
          'powered_by_link' => '<a target="_blank" rel="nofollow" href="https://www.shopify.com">Powered by Shopify</a>'
        ).merge!(objects)
      end

      def routes
        {
          'root_url' => '/', 'account_url' => '/account', 'account_login_url' => '/account/login', 'account_logout_url' => '/account/logout',
          'account_recover_url' => '/account/recover', 'account_register_url' => '/account/register',
          'account_addresses_url' => '/account/addresses', 'account_profile_url' => '/account/profile', 'collections_url' => '/collections',
          'all_products_collection_url' => '/collections/all', 'search_url' => '/search', 'predictive_search_url' => '/search/suggest',
          'cart_url' => '/cart', 'cart_add_url' => '/cart/add', 'cart_change_url' => '/cart/change', 'cart_clear_url' => '/cart/clear',
          'cart_update_url' => '/cart/update', 'product_recommendations_url' => '/recommendations/products',
          'storefront_login_url' => '/customer_authentication/login'
        }.transform_values { |path| @catalog.url(path) }
      end

      # Home pages from before JSON templates keep their sections in settings_data.json.
      def index_sections
        data = @theme.settings_data
        json_sections({ 'sections' => data['sections'] || {}, 'order' => data['content_for_index'] || [] }, 'index', 'template')
          .map { |_, html| html.call }.join
      end

      def country_options
        @catalog.countries.map do |country|
          %(<option#{HTML.attributes('value' => country['name'], 'data-provinces' => JSON.generate(country['provinces']))}>#{HTML.escape(country['name'])}</option>)
        end.join("\n")
      end

      # What Shopify injects, as far as themes rely on it.
      def header
        @catalog.report('object', "content_for_header (only window.Shopify and the theme's own bundles; no analytics, consent or app scripts)")
        shop = @catalog.shop
        root = @catalog.url('/')
        shopify = { 'shop' => shop['permanent_domain'], 'locale' => @catalog.locale, 'country' => @catalog.country['iso_code'],
                    'currency' => { 'active' => shop['currency'], 'rate' => '1.0' }, 'theme' => { 'name' => File.basename(@theme.root), 'id' => 1 },
                    'routes' => { 'root' => root }, 'cdnHost' => "#{@catalog.request.host}/cdn" }
        bundles = Theme::BUNDLES.keys.select { |name| @theme.bundle(name) }.map do |name|
          url = "//#{@catalog.request.host}/cdn/shop/t/1/compiled_assets/#{name}"
          name.end_with?('.css') ? %(<link rel="stylesheet" href="#{url}" media="all">) : %(<script src="#{url}" defer="defer"></script>)
        end
        <<~HTML
          <script>
          window.Shopify = Object.assign(window.Shopify || {}, #{JSON.generate(shopify).gsub('<', '\u003c')});
          Shopify.analytics = { publish: function() {}, subscribe: function() {}, replayQueue: [] };
          Shopify.PaymentButton = { init: function() {} };
          Shopify.loadFeatures = function(features, callback) { if (callback) callback([new Error('Not simulated')]); };
          </script>
          #{bundles.join("\n")}
        HTML
      end
    end
  end
end

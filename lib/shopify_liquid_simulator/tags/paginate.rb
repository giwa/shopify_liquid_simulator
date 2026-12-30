# frozen_string_literal: true

require 'uri'

module ShopifyLiquidSimulator
  module Tags
    # {% paginate array by size, window_size: n %}
    # https://shopify.dev/docs/api/liquid/tags/paginate
    #
    # The current page is read from registers[:query], or from the
    # `current_page` variable when a template is rendered without a request.
    class Paginate < Liquid::Block
      SYNTAX = /\A\s*(#{Liquid::QuotedFragment})\s+by\s+(#{Liquid::QuotedFragment})/o
      DEFAULT_WINDOW = 3

      # Stands in for the object that owns the paginated array, so that inside
      # the block `collection.products` is the current page and everything else
      # on `collection` is unchanged.
      class PageView < Liquid::Drop
        def initialize(target, keys, items)
          super()
          @target = target
          @keys = keys
          @items = items
        end

        def liquid_method_missing(name)
          return @target[name] unless name == @keys.first

          @keys.size == 1 ? @items : PageView.new(@target[name], @keys.drop(1), @items)
        end

        def context=(context)
          super
          @target.context = context if @target.respond_to?(:context=)
        end

        def ==(other)
          @target == (other.is_a?(PageView) ? other.target : other)
        end

        def to_s = @target.to_s
        def to_json(*args) = @target.to_json(*args)

        protected

        attr_reader :target
      end

      def initialize(tag_name, markup, parse_context)
        super
        raise Liquid::SyntaxError, "Syntax Error in 'paginate' - Valid syntax: paginate array by page_size" unless markup =~ SYNTAX

        @array = parse_expression(::Regexp.last_match(1))
        @page_size = parse_expression(::Regexp.last_match(2))
        raise Liquid::SyntaxError, "Array '#{::Regexp.last_match(1)}' is not paginateable" unless @array.is_a?(Liquid::VariableLookup)

        @params = markup.scan(Liquid::TagAttributes).to_h { |name, value| [name, parse_expression(value)] }
      end

      def render_to_output_buffer(context, output)
        items = context.evaluate(@array).to_a
        size = context.evaluate(@page_size).to_i.clamp(1, 250)
        keys = @array.lookups.map { |key| context.evaluate(key) }
        name = context.evaluate(@array.name)
        page_param = page_param(context, [name, *keys])
        page = current_page(context, page_param)
        offset = (page - 1) * size

        slice = items[offset, size] || []
        view = keys.empty? ? slice : PageView.new(context.find_variable(name), keys, slice)
        context.stack do
          context[name] = view
          context['paginate'] = describe(items.size, size, page, page_param, context)
          with_global(context, name, view) { super }
        end
      end

      private

      # Snippets see global objects but not local variables, so a paginated global is swapped for the duration.
      def with_global(context, name, view)
        SharedObjects.offer(context)
        globals = context.static_environments.find { |environment| environment.key?(name) }
        return yield unless globals

        original = globals[name]
        globals[name] = view
        yield
      ensure
        globals[name] = original if globals
      end

      # A list from a setting gets a key of its own, so that it turns its pages independently.
      def page_param(context, path)
        return 'page' unless path.first(2).include?('settings')

        section = context.find_variable('section', raise_on_not_found: false)
        "page_#{Digest::MD5.hexdigest([section && section['id'], *path].join('.'))[0, 6]}"
      end

      def current_page(context, param)
        query = context.registers[:query]
        [(query ? query[param] : context['current_page']).to_i, 1].max
      end

      def describe(count, size, page, param, context)
        pages = (count.to_f / size).ceil
        url = ->(number) { page_url(context, param, number) }
        window = (@params['window_size'] ? context.evaluate(@params['window_size']) : DEFAULT_WINDOW).to_i

        {
          'page_size' => size, 'current_page' => page, 'current_offset' => (page - 1) * size,
          'items' => count, 'pages' => pages, 'page_param' => param,
          'parts' => pages > 1 ? parts(pages, page, window, url) : [],
          'previous' => (link('&laquo; Previous', url.call(page - 1)) if page > 1),
          'next' => (link('Next &raquo;', url.call(page + 1)) if page < pages)
        }
      end

      def parts(pages, current, window, url)
        gap = { 'title' => '&hellip;', 'is_link' => false }
        list = (1..pages).map do |page|
          if page == current then { 'title' => page.to_s, 'is_link' => false }
          elsif [1, pages].include?(page) || (page - current).abs < window then link(page.to_s, url.call(page))
          else gap
          end
        end
        list.chunk_while { |a, b| a.equal?(gap) && b.equal?(gap) }.map(&:first)
      end

      def link(title, url)
        { 'title' => title, 'url' => url, 'is_link' => true }
      end

      def page_url(context, param, number)
        path = context.registers[:path] || context['request.path']
        query = (context.registers[:query] || {}).except('section_id', 'sections').merge(param => number)
        "#{path}?#{URI.encode_www_form(query)}"
      end
    end
  end
end

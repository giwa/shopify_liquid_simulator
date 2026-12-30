# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    module HtmlFilters
      class << self
        # name => content of a file in assets/, or nil. Reads ./assets by default.
        attr_writer :asset_provider

        def asset_provider
          @asset_provider ||= lambda do |name|
            path = File.join('assets', File.basename(name))
            File.read(path) if File.file?(path)
          end
        end
      end

      def link_to(text, url, title = nil, options = {})
        options = title if title.is_a?(Hash)
        title = options.empty? ? title.to_s : nil
        HTML.link(text, options.merge('href' => url, 'title' => title, 'rel' => 'nofollow'))
      end

      def link_to_type(type, options = {}) = HTML.link(type, options.merge('href' => url_for_type(type), 'title' => type))
      def link_to_vendor(vendor, options = {}) = HTML.link(vendor, options.merge('href' => url_for_vendor(vendor), 'title' => vendor))

      def link_to_tag(text, tag)
        HTML.link(text, 'href' => tag_url([tag]), 'title' => "Show products matching tag #{tag}")
      end

      def link_to_add_tag(text, tag)
        HTML.link(text, 'href' => tag_url(current_tags | [tag]), 'title' => "Narrow selection to products matching tag #{tag}")
      end

      def link_to_remove_tag(text, tag)
        HTML.link(text, 'href' => tag_url(current_tags - [tag]), 'title' => "Remove tag #{tag}")
      end

      def highlight_active_tag(tag)
        current_tags.include?(tag) ? %(<span class="active">#{tag}</span>) : tag
      end

      def customer_login_link(text) = HTML.link(text, 'href' => "#{@context.registers[:root]}/account/login", 'id' => 'customer_login_link')
      def customer_logout_link(text) = HTML.link(text, 'href' => "#{@context.registers[:root]}/account/logout", 'id' => 'customer_logout_link')
      def customer_register_link(text) = HTML.link(text, 'href' => "#{@context.registers[:root]}/account/register", 'id' => 'customer_register_link')

      def script_tag(url, options = {})
        "<script#{HTML.attributes({ 'src' => url, 'type' => 'text/javascript' }.merge(options.except('src')))}></script>"
      end

      def stylesheet_tag(url, options = {})
        attrs = { 'href' => url, 'rel' => 'stylesheet', 'type' => 'text/css', 'media' => 'all' }
        "<link#{HTML.attributes(attrs.merge(options.except('href', 'rel', 'preload')))} />"
      end

      def preload_tag(url, options = {})
        "<link#{HTML.attributes({ 'href' => url }.merge(options).merge('rel' => 'preload'))}>"
      end

      def inline_asset_content(name)
        (@context.registers[:asset_provider] || HtmlFilters.asset_provider).call(name) ||
          raise(Liquid::FileSystemError, "Could not find asset assets/#{name}")
      end

      # A plain box in place of Shopify's illustration.
      def placeholder_svg_tag(name, css_class = nil)
        attrs = { 'xmlns' => 'http://www.w3.org/2000/svg', 'viewBox' => '0 0 525.5 525.5', 'class' => css_class, 'data-placeholder' => name }
        %(<svg#{HTML.attributes(attrs)}><path d="M60 60h405v405H60z" fill="none" stroke="currentColor"/></svg>)
      end

      # The card's name in a frame, in place of its logo.
      def payment_type_svg_tag(type, options = {})
        title = type.to_s.split('_').map(&:capitalize).join(' ')
        attrs = { 'xmlns' => 'http://www.w3.org/2000/svg', 'role' => 'img', 'viewBox' => '0 0 38 24', 'width' => '38', 'height' => '24',
                  'aria-labelledby' => "pi-#{type}" }.merge(options)
        frame = '<rect x=".5" y=".5" width="37" height="23" rx="2.5" stroke="#000" stroke-opacity=".07" fill="none"/>'
        %(<svg#{HTML.attributes(attrs)}><title id="pi-#{type}">#{title}</title>#{frame}</svg>)
      end

      def default_pagination(paginate, options = {})
        anchor = "##{options['anchor']}" if options['anchor']
        spans = Array(property(paginate, 'parts')).map do |part|
          css = part['title'] == '&hellip;' ? 'deco' : 'page'
          part['is_link'] ? page_span(css, part, part['title'], anchor) : page_label(css, part['title'])
        end
        previous = property(paginate, 'previous')
        following = property(paginate, 'next')
        spans.unshift(page_span('prev', previous, options['previous'] || previous['title'], anchor)) if previous
        spans.push(page_span('next', following, options['next'] || following['title'], anchor)) if following
        spans.join(' ')
      end

      def default_errors(errors)
        messages = Array(property(errors, 'messages')&.values)
        messages = errors.map { |field| "#{field.to_s.capitalize} is invalid" } if errors.is_a?(Array)
        return '' if messages.empty?

        %(<div class="errors"><ul>#{messages.map { |message| "<li>#{HTML.escape(message)}</li>" }.join}</ul></div>)
      end

      # Accelerated checkout is Shopify's own script. This is an inert button in the same container.
      def payment_button(_form)
        note_unsupported('payment_button (accelerated checkout)')
        '<div data-shopify="payment-button" class="shopify-payment-button">' \
          '<button type="button" class="shopify-payment-button__button" disabled>Buy it now</button></div>'
      end

      def payment_terms(_form) = not_simulated('payment_terms')
      def login_button(_shop, _options = {}) = not_simulated('login_button')
      def avatar(_customer) = not_simulated('avatar')

      private

      def not_simulated(name)
        note_unsupported(name)
        "<!-- #{name} is not simulated -->"
      end

      def current_tags = Array(@context['current_tags'])

      def tag_url(tags)
        base = @context['collection.url'] || @context['blog.url']&.then { |url| "#{url}/tagged" } || '/collections/all'
        [base, tags.map { |tag| handleize(tag) }.join('+')].reject(&:empty?).join('/')
      end

      def page_label(css, title)
        css == 'deco' ? %(<span class="deco">#{title}</span>) : %(<span class="page current">#{title}</span>)
      end

      def page_span(css, part, title, anchor)
        %(<span class="#{css}"><a href="#{HTML.escape("#{part['url']}#{anchor}")}" title="">#{title}</a></span>)
      end
    end
  end
end

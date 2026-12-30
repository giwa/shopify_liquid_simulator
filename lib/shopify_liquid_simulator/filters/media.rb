# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    # An image is a Hash or Drop with src, width, height and alt. src is what
    # Shopify stores: files/x.jpg, products/x.jpg, shopify://shop_images/x.jpg or a full URL.
    module MediaFilters
      # A URL that still knows its image, so image_tag can fill in alt, width and height.
      class ImageUrl < String
        attr_reader :image, :alt, :params

        def initialize(url, image: nil, alt: nil, params: {})
          super(url)
          @image = image
          @alt = alt
          @params = params
        end
      end

      IMAGE_PARAMS = %w[crop crop_height crop_left crop_top crop_width format height pad_color quality width].freeze
      MAX_IMAGE_SIZE = 5760
      SRCSET_WIDTHS = [352, 832, 1200, 1920].freeze
      NAMED_SIZES = %w[pico icon thumb small compact medium large grande original master].freeze
      EMBEDS = { 'youtube' => 'https://www.youtube.com/embed/', 'vimeo' => 'https://player.vimeo.com/video/' }.freeze

      def image_url(input, params = {})
        image, alt = find_image(input)
        return if image.nil?

        params = params.slice(*IMAGE_PARAMS).compact
        # The reference says this is an error, but Shopify's own theme Dawn relies on getting the unsized URL.
        unless params['crop'] == 'region' || params.key?('width') || params.key?('height')
          note_unsupported('image_url without width or height (an error, according to the reference)')
        end

        too_big = %w[width height].find { |side| params[side].to_i > MAX_IMAGE_SIZE }
        raise Liquid::ArgumentError, "image_url #{too_big} must be at most #{MAX_IMAGE_SIZE}" if too_big

        build_image_url(image, alt, params)
      end

      def image_tag(url, options = {})
        attrs = image_dimensions(url).merge(options.slice('width', 'height')) unless options.key?('width') || options.key?('height')
        attrs ||= options.slice('width', 'height')
        custom = options.except('width', 'height', 'widths', 'srcset', 'alt', 'preload', 'sizes', 'loading', 'class')

        alt = options.fetch('alt') { url.alt if url.is_a?(ImageUrl) }
        srcset = options.key?('srcset') ? options['srcset'] : srcset(url, options['widths'], attrs['width'])
        list = { 'src' => url, 'alt' => alt.to_s, 'srcset' => srcset, 'width' => attrs['width'], 'height' => attrs['height'],
                 'loading' => options['loading'], 'sizes' => options['sizes'], 'class' => options['class'] }
        "<img#{HTML.attributes(list.merge('style' => focal_style(url)).merge(custom))}>"
      end

      def img_url(input, size = nil, options = {})
        options = size if size.is_a?(Hash)
        image, alt = find_image(input)
        return if image.nil?

        ImageUrl.new(sized_url(image_src(image), size.is_a?(String) ? size : 'small'), image: image, alt: alt, params: options)
      end
      alias product_img_url img_url
      alias article_img_url img_url

      # Shopify's reference shows the unsized URL when no size is given.
      def collection_img_url(input, size = nil)
        size ? img_url(input, size) : (image = find_image(input)&.first) && image_src(image)
      end

      def asset_img_url(name, size = 'small') = sized_url(asset_url(name), size)
      def file_img_url(name, size = 'small') = sized_url(file_url(name), size)

      def img_tag(input, alt = '', css_class = nil, size = 'small')
        url = input.is_a?(String) ? input : img_url(input, size)
        css = %( class="#{HTML.escape(css_class)}") if css_class
        %(<img src="#{HTML.escape(url)}" alt="#{HTML.escape(alt)}"#{css} />)
      end

      def media_tag(media, options = {})
        case property(media, 'media_type')
        when 'external_video' then external_video_tag(external_video_url(media), options)
        when 'video' then video_tag(media, { 'controls' => true }.merge(options))
        when 'model' then model_viewer_tag(media, options)
        else image_tag(image_url(media, 'width' => (options['image_size'] || 1024).to_i), options.except('image_size'))
        end
      end

      def video_tag(media, options = {})
        size = options['image_size'] || 'small'
        poster = options['poster'] || img_url(property(media, 'preview_image'), size)
        attrs = { 'playsinline' => true, 'autoplay' => options['autoplay'], 'loop' => options['loop'], 'muted' => options['muted'],
                  'controls' => options['controls'], 'preload' => 'metadata', 'aria-label' => property(media, 'alt'),
                  'poster' => poster }.merge(options.except('image_size', 'poster'))
        sources = Array(property(media, 'sources')).reject { |source| options['loop'] && property(source, 'format') == 'm3u8' }
        tags = sources.map do |source|
          %(<source#{HTML.attributes('src' => local_url(property(source, 'url')), 'type' => property(source, 'mime_type'))}>)
        end
        "<video#{HTML.attributes(attrs)}>#{tags.join}<img#{HTML.attributes('src' => poster)}></video>"
      end

      def external_video_url(media, params = {})
        base = EMBEDS.fetch(property(media, 'host')) { return property(media, 'embed_url') }
        defaults = {}
        if property(media, 'host') == 'youtube'
          defaults = { 'controls' => 1, 'enablejsapi' => 1, 'modestbranding' => 1,
                       'origin' => "https://#{@context['shop.permanent_domain'] || 'example.myshopify.com'}", 'playsinline' => 1, 'rel' => 0 }
        end
        url = "#{base}#{property(media, 'external_id')}?#{URI.encode_www_form(defaults.merge(params).sort)}"
        ImageUrl.new(url, alt: property(media, 'alt'))
      end

      def external_video_tag(url, options = {})
        return external_video_tag(external_video_url(url), options) unless url.is_a?(String)

        attrs = { 'frameborder' => '0', 'allow' => 'accelerometer; autoplay; encrypted-media; gyroscope; picture-in-picture',
                  'allowfullscreen' => true }.merge(options)
        title = url.alt if url.is_a?(ImageUrl)
        "<iframe#{HTML.attributes(attrs.merge('src' => url, 'title' => title))}></iframe>"
      end

      def model_viewer_tag(media, options = {})
        source = Array(property(media, 'sources')).first
        attrs = options.except('image_size').merge(
          'src' => local_url(property(source, 'url')), 'camera-controls' => 'true', 'style' => '--poster-color: transparent;',
          'data-shopify-feature' => '1.12', 'data-shopify-media-id' => property(media, 'id'), 'alt' => property(media, 'alt'),
          'poster' => img_url(property(media, 'preview_image'), options['image_size'] || 'small')
        ) { |_name, custom, _default| custom }
        note_unsupported('model_viewer_tag (Google model-viewer script is not loaded)')
        "<model-viewer#{HTML.attributes(attrs)}></model-viewer>"
      end

      private

      # Returns [image, alt]. Resources lead to their image, and lend it their title.
      def find_image(input)
        return [input, nil] if input.is_a?(String) && !input.empty?

        while input
          title ||= property(input, 'title')
          return [input, property(input, 'alt') || title] if property(input, 'src').is_a?(String)

          input = %w[featured_image image preview_image].lazy.filter_map { |name| property(input, name) }.first
          return [input, title] if input.is_a?(String)
        end
      end

      def image_src(image)
        local_url(image.is_a?(String) ? image : property(image, 'src'))
      end

      def local_url(src)
        case src
        when nil, %r{\A(https?:)?//}, %r{\A/} then src
        when %r{\Ashopify://shop_images/(.+)}, %r{\Ashopify://files/\w+/(.+)} then cdn("shop/files/#{::Regexp.last_match(1)}")
        else cdn("shop/#{src}")
        end
      end

      def build_image_url(image, alt, params)
        path, query = image_src(image).split('?', 2)
        merged = URI.decode_www_form(query.to_s).to_h.merge(params)
        url = merged.empty? ? path : "#{path}?#{URI.encode_www_form(merged.sort)}"
        ImageUrl.new(url, image: image, alt: alt, params: params)
      end

      def image_dimensions(url)
        return {} unless url.is_a?(ImageUrl)

        width, height = url.params.values_at('width', 'height').map { |side| side&.to_i }
        ratio = image_ratio(url.image)
        width ||= (height * ratio).round if height && ratio
        height ||= (width / ratio).round if width && ratio
        { 'width' => width, 'height' => height }.compact
      end

      def image_ratio(image)
        width = property(image, 'width')
        height = property(image, 'height')
        width.to_f / height if width.to_f.positive? && height.to_f.positive?
      end

      def srcset(url, widths, tag_width)
        max = url.params['width'] if url.is_a?(ImageUrl)
        return if max.nil?

        list = widths.to_s.split(',').map(&:to_i)
        list = (SRCSET_WIDTHS.select { |width| width <= max.to_i } + [tag_width&.to_i].compact).uniq.sort if list.empty?
        entries = list.map { |width| "#{url.sub(/(?<=[?&])width=\d+/, "width=#{width}")} #{width}w" }
        entries.join(', ') unless entries.empty?
      end

      def focal_style(url)
        point = property(property(url.image, 'presentation'), 'focal_point') if url.is_a?(ImageUrl)
        "object-position:#{property(point, 'x')}% #{property(point, 'y')}%;" if point.is_a?(Hash)
      end

      def sized_url(url, size)
        return url if %w[original master].include?(size) && NAMED_SIZES.include?(size)

        url.sub(%r{(\.\w+)(\?[^/]*)?\z}) { "_#{size}#{::Regexp.last_match(1)}#{::Regexp.last_match(2)}" }
      end
    end
  end
end

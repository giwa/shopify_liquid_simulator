# frozen_string_literal: true

module ShopifyLiquidSimulator
  class Server
    # The settings of a theme, section or block: the values that were saved, or
    # the defaults of the schema, turned into the objects that Liquid expects.
    # https://shopify.dev/docs/storefronts/themes/architecture/settings/input-settings
    class Settings
      RESOURCES = %w[product collection page blog article metaobject].freeze
      SYSTEM_FONTS = %w[arial courier_new garamond georgia helvetica lucida_grande monaco palatino system_ui tahoma times_new_roman
                        trebuchet_ms verdana].freeze
      DYNAMIC = /\A\s*\{\{(.*)\}\}\s*\z/m

      def initialize(theme, catalog, environment)
        @theme = theme
        @catalog = catalog
        @environment = environment
      end

      # The `settings` object.
      def theme_settings = @theme_settings ||= resolve(@theme.settings_schema, @theme.settings_data, palette_context)

      # context is where dynamic sources such as {{ product.title }} are evaluated.
      def resolve(schema, saved, context)
        schema.each_with_object({}) do |setting, values|
          id = setting['id'] or next
          value = saved.key?(id) ? saved[id] : default(setting)
          values[id] = convert(setting, dynamic(value, setting['type'], context))
        end
      end

      # The {settings} of each color scheme, by id.
      def color_schemes
        @color_schemes ||= begin
          setting = @theme.settings_schema.find { |candidate| candidate['type'] == 'color_scheme_group' }
          setting ? color_scheme_group(setting, @theme.settings_data[setting['id']] || {}) : {}
        end
      end

      private

      # Colors of a theme can refer to its palette, as in {{ settings.color_palette.primary }}.
      def palette_context
        @palette_context ||= begin
          palettes = resolve(@theme.settings_schema.select { |setting| setting['type'] == 'color_palette' }, @theme.settings_data, nil)
          Liquid::Context.build(environment: @environment, static_environments: { 'settings' => palettes })
        end
      end

      def default(setting)
        value = setting['default']
        value.is_a?(String) && value.start_with?('t:') ? editor_text(value.delete_prefix('t:')) : value
      end

      # Defaults such as t:sections.header.title are texts of the *.schema.json locale files.
      def editor_text(key)
        @editor_texts ||= @theme.translations(@catalog.locale, '.schema')
        text = @editor_texts.dig(*key.split('.'))
        @catalog.report('translation', "t:#{key}") unless text
        text.to_s
      end

      def dynamic(value, type, context)
        return value unless value.is_a?(String) && context && (value.include?('{{') || (type == 'liquid' && value.include?('{%')))

        if (expression = value[DYNAMIC, 1]) && !expression.include?('{{')
          Liquid::Variable.new(expression, Liquid::ParseContext.new(environment: @environment)).render(context)
        else
          Liquid::Template.parse(value, environment: @environment).root.render_to_output_buffer(context, +'')
        end
      end

      def convert(setting, value)
        type = setting['type']
        case type
        when 'color' then value.to_s.empty? ? nil : Filters::ColorDrop.new(value.to_s)
        when 'color_palette' then (value || {}).transform_values { |color| Filters::ColorDrop.new(color.is_a?(Hash) ? color['value'] : color) }
        when 'color_scheme' then color_schemes[value] || color_schemes.values.first
        when 'color_scheme_group' then Lookup.new(-> { color_schemes.values }) { |id| color_schemes[id] }
        when 'font_picker' then font(value)
        when 'image_picker' then value.is_a?(String) ? @catalog.image(value) : value
        when 'video' then value.is_a?(String) ? @catalog.video(value) : value
        when 'video_url' then video_url(value)
        when 'url' then value.is_a?(String) ? @catalog.link_url(value) : value
        when 'link_list' then value.is_a?(String) ? @catalog.linklist(value) : value
        when *RESOURCES then value.is_a?(String) ? resource(type, value, setting) : value
        when /\A(#{RESOURCES.join('|')})_list\z/o
          kind = ::Regexp.last_match(1)
          Array(value).filter_map { |item| item.is_a?(String) ? resource(kind, item, setting) : item }
        when 'checkbox' then value == true
        when 'text', 'textarea', 'richtext', 'inline_richtext', 'html' then value.to_s
        else value
        end
      end

      def resource(type, value, setting)
        handle = value.sub(%r{\Ashopify://\w+/}, '')
        return if handle.empty?

        found = type == 'metaobject' ? @catalog.metaobject(setting['metaobject_type'], handle) : @catalog.public_send(type, handle)
        @catalog.report('data', "#{type} #{handle}") unless found
        found
      end

      def color_scheme_group(setting, schemes)
        definition = setting['definition'] || []
        schemes.to_h do |id, scheme|
          values = scheme['settings'] || {}
          [id, Resource.new('color_scheme', { 'id' => id, 'name' => id, 'settings' => resolve(definition, values, palette_context) }, @catalog)]
        end
      end

      def font(value)
        family, style = value.to_s.match(/\A(.+)_([nio]\d)\z/)&.captures
        return unless family

        serif = family.match?(/serif\z|garamond|georgia|times|palatino|playfair|lora|merriweather/) && !family.include?('sans')
        { 'family' => family.split('_').map(&:capitalize).join(' '), 'weight' => style[1].to_i * 100,
          'style' => style.start_with?('n') ? 'normal' : 'italic', 'fallback_families' => serif ? 'serif' : 'sans-serif',
          'baseline_ratio' => 0.133, 'variants' => [], 'system?' => SYSTEM_FONTS.include?(family) }
      end

      def video_url(value)
        id = value.to_s[%r{(?:youtu\.be/|[?&]v=|/embed/|/shorts/|vimeo\.com/(?:video/)?)([\w-]+)}, 1] or return
        Resource.new('video_url', { 'id' => id, 'type' => value.include?('vimeo') ? 'vimeo' : 'youtube', 'name' => value }, @catalog)
      end
    end
  end
end

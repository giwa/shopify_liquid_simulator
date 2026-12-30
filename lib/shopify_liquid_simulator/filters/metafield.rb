# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    # A metafield is a Hash or Drop with type and value.
    module MetafieldFilters
      REFERENCES = %w[collection_reference page_reference product_reference variant_reference].freeze
      MEASUREMENTS = %w[dimension volume weight].freeze
      RICH_TEXT_TAGS = { 'paragraph' => 'p', 'list-item' => 'li' }.freeze

      def metafield_tag(metafield, options = {})
        type, value = resolve_metafield(metafield, options['field'])
        return '' if type.nil?

        css = { 'class' => "metafield-#{type}" }
        case type
        when *REFERENCES
          HTML.link(HTML.escape(property(value, 'title')), { 'href' => property(value, 'url') }.merge(css))
        when 'url' then HTML.link(HTML.escape(value.to_s.sub(%r{\Ahttps?://}, '')), { 'href' => value }.merge(css))
        when 'date' then element('time', date(value, '%B %-d, %Y'), { 'datetime' => value }.merge(css))
        when 'date_time' then element('time', date(value, '%b %-d, %Y, %-I:%M %P'), { 'datetime' => value }.merge(css))
        when 'json' then element('script', JSON.generate(value), { 'type' => 'application/json' }.merge(css))
        when 'multi_line_text_field' then element('span', HTML.escape(value).gsub("\n", "<br />\n"), css)
        when 'rich_text_field' then element('div', rich_text(value), css)
        when 'list.single_line_text_field'
          items = Array(value).map { |item| element('li', HTML.escape(item), 'class' => 'metafield-single_line_text_field') }
          element(options['list_format'] == 'ordered' ? 'ol' : 'ul', items.join, 'class' => 'metafield-single_line_text_field-array')
        when *MEASUREMENTS
          number = element('span', "#{measurement_value(value)} ", 'class' => "metafield-#{type}_value")
          element('span', number + element('span', property(value, 'unit'), 'class' => "metafield-#{type}_unit"), css)
        when 'file_reference' then file_tag(value, css)
        else element('span', HTML.escape(metafield_text({ 'type' => type, 'value' => value })), { 'class' => "metafield-#{type}" })
        end
      end

      def metafield_text(metafield, options = {})
        type, value = resolve_metafield(metafield, options['field'])
        case type
        when *REFERENCES then property(value, 'title')
        when 'money' then money_with_currency(value.is_a?(Hash) ? (value['amount'].to_r * 100).to_i : value)
        when 'rating' then value.is_a?(Hash) ? value['value'] : value
        when 'json' then JSON.generate(value)
        when 'file_reference' then file_src(value)
        when 'list.single_line_text_field' then sentence(Array(value))
        when 'rich_text_field' then rich_text(value).gsub(/<[^>]+>/, ' ').squeeze(' ').strip
        when *MEASUREMENTS then "#{measurement_value(value)} #{property(value, 'unit')}"
        else
          note_unsupported("metafield type #{type}") if type.to_s.start_with?('list.')
          value
        end
      end

      private

      # A metaobject reference stands for one of its fields.
      def resolve_metafield(metafield, field)
        type = property(metafield, 'type')
        value = property(metafield, 'value')
        case type
        when 'metaobject_reference' then ['single_line_text_field', property(value, field)]
        when 'list.metaobject_reference' then ['list.single_line_text_field', Array(value).map { |item| property(item, field) }]
        else [type, value]
        end
      end

      def file_src(file) = local_url(property(file, 'src') || property(file, 'url'))

      def file_tag(file, css)
        return video_tag(file) if property(file, 'media_type') == 'video'
        return "<img#{HTML.attributes({ 'src' => file_src(file), 'alt' => property(file, 'alt'), 'loading' => 'lazy' }.merge(css))}>" \
          if property(file, 'src')

        preview = "<img#{HTML.attributes('src' => file_src(property(file, 'preview_image')), 'loading' => 'lazy')}>"
        HTML.link(preview, { 'href' => file_src(file) }.merge(css))
      end

      def element(name, content, attrs) = "<#{name}#{HTML.attributes(attrs)}>#{content}</#{name}>"

      def measurement_value(value)
        number = property(value, 'value').to_f.round(2)
        number == number.to_i ? number.to_i : number
      end

      def sentence(items)
        items.size > 2 ? "#{items[0..-2].join(', ')}, and #{items.last}" : items.join(' and ')
      end

      # https://shopify.dev/docs/apps/build/metafields/list-of-data-types#rich-text-formatting
      def rich_text(node)
        node = JSON.parse(node) if node.is_a?(String)
        inner = Array(node['children']).map { |child| rich_text(child) }.join
        case node['type']
        when 'root' then inner
        when 'text'
          text = HTML.escape(node['value'])
          text = "<strong>#{text}</strong>" if node['bold']
          node['italic'] ? "<em>#{text}</em>" : text
        when 'heading' then "<h#{node['level']}>#{inner}</h#{node['level']}>"
        when 'list' then node['listType'] == 'ordered' ? "<ol>#{inner}</ol>" : "<ul>#{inner}</ul>"
        when 'link' then HTML.link(inner, 'href' => node['url'], 'title' => node['title'], 'target' => node['target'])
        else
          tag = RICH_TEXT_TAGS.fetch(node['type'], 'span')
          "<#{tag}>#{inner}</#{tag}>"
        end
      end
    end
  end
end

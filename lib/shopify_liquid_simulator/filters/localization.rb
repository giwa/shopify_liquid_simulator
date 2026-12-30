# frozen_string_literal: true

require 'cgi'

module ShopifyLiquidSimulator
  module Filters
    # Translations come from registers[:translations], the parsed content of a
    # storefront locale file. registers[:section_translations] is looked up first.
    module LocalizationFilters
      # Shopify's reference shows abbreviated_date only. The others follow the
      # English formats Shopify documented earlier.
      DATE_FORMATS = {
        'abbreviated_date' => '%b %-d, %Y', 'basic' => '%-m/%-d/%Y', 'date' => '%B %-d, %Y',
        'date_at_time' => '%B %-d, %Y at %-I:%M %P', 'default' => '%A, %B %-d, %Y at %-I:%M %P %z',
        'on_date' => 'on %b %-d, %Y', 'short' => '%-d %b %H:%M', 'long' => '%B %-d, %Y %H:%M'
      }.freeze

      def translate(key, params = {})
        params = {} unless params.is_a?(Hash)
        text = find_translation(key.to_s, params['count'])
        unless text
          ShopifyLiquidSimulator.unsupported(@context, 'translation', key.to_s)
          return "Translation missing: #{locale_code}.#{key}"
        end

        text = text.to_s.gsub(/\{\{\s*(\w+)\s*\}\}/) { params[::Regexp.last_match(1)].to_s }
        key.to_s.end_with?('_html') ? text : text.gsub(/[&<>"]/, CGI::TABLE_FOR_ESCAPE_HTML__)
      end
      alias t translate

      def date(input, format = nil, options = {})
        options = format if format.is_a?(Hash)
        super(input, options['format'] ? date_format(options['format']) : format)
      end

      def time_tag(input, format = nil, options = {})
        options = format if format.is_a?(Hash)
        time = Liquid::Utils.to_date(input)
        return input unless time

        text = format.is_a?(Hash) || format.nil? ? date(input, 'format' => options['format'] || 'default') : date(input, format)
        datetime = options['datetime'] ? time.strftime(options['datetime']) : time.to_time.getutc.strftime('%Y-%m-%dT%H:%M:%SZ')
        %(<time datetime="#{datetime}">#{text}</time>)
      end

      def format_address(address)
        name = property(address, 'name') || [property(address, 'first_name'), property(address, 'last_name')].compact.join(' ')
        region = property(address, 'province_code') || property(address, 'province')
        city = [property(address, 'city'), region, property(address, 'zip')].reject { |part| part.to_s.empty? }.join(' ')
        lines = [name, property(address, 'company'), property(address, 'address1'), property(address, 'address2'), city,
                 country_name(property(address, 'country'))]
        "<p>#{lines.reject { |line| line.to_s.empty? }.map { |line| HTML.escape(line) }.join('<br>')}</p>"
      end

      def weight_with_unit(grams, unit = nil)
        unit ||= @context['shop.weight_unit'] || 'kg'
        per_unit = { 'g' => 1, 'kg' => 1000, 'oz' => 28.349523125, 'lb' => 453.59237 }.fetch(unit, 1)
        value = (Liquid::Utils.to_number(grams) / per_unit.to_f).round(2)
        "#{value == value.to_i ? value.to_i : value} #{unit}"
      end

      private

      def country_name(country) = property(country, 'name') || country

      def locale_code
        @context.registers[:locale] || @context['request.locale.iso_code'] || 'en'
      end

      def find_translation(key, count = nil)
        found = %i[section_translations translations].lazy.filter_map do |register|
          (@context.registers[register] || {}).dig(*key.split('.'))
        rescue TypeError # a prefix of the key is itself a text
          nil
        end.first
        return found unless found.is_a?(Hash)

        # shortcut: zero/one/other only, add CLDR rules when a theme needs few/many/two
        plural = { 0 => 'zero', 1 => 'one' }[count.to_i] unless count.nil?
        found[plural] || found['other']
      end

      def date_format(name)
        find_translation("date_formats.#{name}") || DATE_FORMATS[name] ||
          raise(Liquid::ArgumentError, "unknown date format '#{name}'")
      end
    end
  end
end

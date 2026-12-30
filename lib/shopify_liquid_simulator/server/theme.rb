# frozen_string_literal: true

require 'json'

module ShopifyLiquidSimulator
  class Server
    # The files of a theme. They are read again when they change on disk.
    class Theme
      SCHEMA = /\{%-?\s*schema\s*-?%\}(.*?)\{%-?\s*endschema\s*-?%\}/m
      BUNDLES = {
        'scripts.js' => %w[sections javascript], 'block-scripts.js' => %w[blocks javascript],
        'snippet-scripts.js' => %w[snippets javascript], 'styles.css' => ['{sections,blocks,snippets}', 'stylesheet']
      }.freeze

      attr_reader :root

      def initialize(root, environment)
        raise ArgumentError, "#{root} is not a directory" unless File.directory?(root)

        @root = File.realpath(root)
        raise ArgumentError, "#{root} is not a theme: it has no templates directory" unless Dir.exist?(File.join(@root, 'templates'))

        @environment = environment
        @cache = {}
      end

      # Names come from URLs and from theme code, so a name that climbs out of its directory counts as missing.
      def path(name)
        return if name.split('/').include?('..')

        full = File.expand_path(name, @root)
        full if full.start_with?("#{@root}/") && File.file?(full)
      end

      def exist?(name) = !path(name).nil?
      def read(name) = (file = path(name)) && File.binread(file).force_encoding('UTF-8')

      # Shopify accepts comments and trailing commas in a theme's JSON.
      def json(name)
        cached(name, :json) { |text| parse_json(text) }
      rescue JSON::ParserError => e
        raise Liquid::SyntaxError, "#{name} is not valid JSON: #{e.message.lines.first.strip}"
      end

      def liquid(name)
        cached(name, :liquid) do |text|
          Liquid::Template.parse(text, environment: @environment, line_numbers: true).tap { |template| template.name = name }
        rescue Liquid::Error => e
          e.template_name = name
          raise
        end
      end

      # The {% schema %} of sections/x.liquid or blocks/x.liquid.
      def schema(name)
        cached(name, :schema) { |text| (source = text[SCHEMA, 1]) ? parse_json(source) : {} } || {}
      rescue JSON::ParserError => e
        raise Liquid::SyntaxError, "The schema of #{name} is not valid JSON: #{e.message.lines.first.strip}"
      end

      # templates/product.alternate.json, templates/product.json and so on.
      def template(name, suffix = nil)
        names = suffix.to_s.empty? ? [name] : ["#{name}.#{suffix}", name]
        names.product(%w[json liquid]).map { |base, type| "templates/#{base}.#{type}" }.find { |file| exist?(file) }
      end

      def default_locale = locale_files.filter_map { |file| file[%r{/([\w-]+)\.default\.json\z}, 1] }.first || 'en'

      # A text missing from the locale's file is taken from the default locale's.
      def translations(locale, type = '')
        fallback = json("locales/#{default_locale}.default#{type}.json") || {}
        own = json("locales/#{locale}#{type}.json") || json("locales/#{locale}.default#{type}.json") || {}
        deep_merge(fallback, own)
      end

      def section_groups = Dir[File.join(@root, 'sections', '*.json')].map { |file| File.basename(file, '.json') }
      def settings_schema = (json('config/settings_schema.json') || []).flat_map { |group| group['settings'] || [] }

      def settings_data
        data = json('config/settings_data.json') || {}
        current = data['current'] || {}
        current.is_a?(String) ? data.dig('presets', current) || {} : current
      end

      # The {% javascript %} and {% stylesheet %} of all sections, blocks and snippets.
      def bundle(name)
        folder, tag = BUNDLES.fetch(name) { return }
        parts = Dir[File.join(@root, folder, '*.liquid')].flat_map do |file|
          File.read(file, encoding: 'UTF-8').scan(/\{%-?\s*#{tag}\s*-?%\}(.*?)\{%-?\s*end#{tag}\s*-?%\}/m).map do |(code)|
            tag == 'javascript' ? "(function() {\n#{code}\n})();" : code
          end
        end
        parts.join("\n") unless parts.empty?
      end

      # Stands in for Liquid's cache of parsed snippets, so that they are parsed once and not once per request.
      def [](key)
        name = "snippets/#{key.sub(/:\w*\z/, '')}.liquid"
        liquid(name) if exist?(name)
      end

      def []=(_key, _template); end

      private

      def locale_files = Dir[File.join(@root, 'locales', '*.json')]

      def parse_json(text)
        [%r{/\*.*?\*/|//[^\n]*}m, /,(?=\s*[}\]])/].each do |extra|
          text = text.gsub(/"(?:\\.|[^"\\])*"|#{extra}/m) { |match| match.start_with?('"') ? match : '' }
        end
        JSON.parse(text)
      end

      def cached(name, kind)
        file = path(name) or return
        stamp = File.mtime(file)
        known, value = @cache[[name, kind]]
        return value if known == stamp

        yield(read(name)).tap { |result| @cache[[name, kind]] = [stamp, result] }
      end

      def deep_merge(base, more)
        base.merge(more) { |_key, old, new| old.is_a?(Hash) && new.is_a?(Hash) ? deep_merge(old, new) : new }
      end
    end
  end
end

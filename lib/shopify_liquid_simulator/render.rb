# frozen_string_literal: true

module ShopifyLiquidSimulator
  # Shopify's objects are visible inside a rendered snippet, but variables made
  # with assign or capture are not. Liquid hides everything passed to
  # Template#render from snippets, so the ones named after a Shopify object are
  # offered again, as a live view.
  class SharedObjects
    # The global objects of https://shopify.dev/docs/api/liquid/objects, and
    # those a template, section or block makes available.
    NAMES = %w[
      additional_checkout_buttons all_country_option_tags all_products article articles block blog blogs canonical_url
      cart checkout closest collection collections content_for_additional_checkout_buttons content_for_header content_for_index
      content_for_layout country_option_tags current_page current_tags customer gift_card handle images linklists localization
      metaobject metaobjects order page page_description page_image page_title pages policy powered_by_link predictive_search
      product recommendations request robots routes scripts search section settings shop template theme
    ].to_set.freeze

    def self.offer(context)
      return if context.static_environments.any?(self)

      environments = context.environments.reject(&:empty?)
      return if environments.empty?

      context.instance_variable_set(:@static_environments, [*context.static_environments, new(environments)].freeze)
    end

    def initialize(environments)
      @environments = environments
    end

    def key?(name) = NAMES.include?(name) && !owner(name).nil?
    def [](name) = (owner(name)[name] if key?(name))

    def []=(name, value)
      owner(name)[name] = value
    end

    private

    def owner(name) = @environments.find { |environment| environment.key?(name) }
  end

  # Feeds snippets from Render.snippet_provider to Liquid's own render and
  # include tags, unless the host configured a file system of its own.
  module ProvidedSnippets
    module FileSystem
      def self.read_template_file(name)
        Render.snippet_provider.call(name) ||
          raise(Liquid::FileSystemError, "Could not find asset snippets/#{name}.liquid")
      end
    end

    def render_to_output_buffer(context, output)
      context.registers[:file_system] = FileSystem if context.registers[:file_system].instance_of?(Liquid::BlankFileSystem)
      super
    end
  end

  class Render < Liquid::Render
    include ProvidedSnippets

    # {% render block %}: a variable that holds an app block, instead of the name of a snippet.
    # https://shopify.dev/docs/storefronts/themes/architecture/sections/section-schema#render-app-blocks
    APP_BLOCK = /\A\s*(#{Liquid::VariableSegment}+)\s*\z/o

    class << self
      attr_writer :snippet_provider

      def snippet_provider
        @snippet_provider ||= method(:default_snippet_provider)
      end

      private

      def default_snippet_provider(name)
        File.read(File.join('snippets', "#{name}.liquid"))
      rescue Errno::ENOENT
        nil
      end
    end

    def initialize(tag_name, markup, options)
      if markup =~ APP_BLOCK
        @app_block = Liquid::VariableLookup.parse(::Regexp.last_match(1))
        @attributes = {}
      end
      super
    end

    def parse_with_selected_parser(markup)
      super unless @app_block
    end

    def render_to_output_buffer(context, output)
      return skip_app_block(context, output) if @app_block

      SharedObjects.offer(context)
      super
    end

    private

    # The code of an app block is in the app, not in the theme.
    def skip_app_block(context, output)
      block = context.evaluate(@app_block)
      type = block['type'] if block.is_a?(Hash) || block.is_a?(Liquid::Drop)
      ShopifyLiquidSimulator.unsupported(context, 'app block', (type || @app_block.name).to_s)
      output << "<!-- app block #{HTML.escape(type || @app_block.name)} is not simulated -->"
    end
  end

  class Include < Liquid::Include
    include ProvidedSnippets
  end
end

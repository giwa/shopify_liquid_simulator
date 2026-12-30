# frozen_string_literal: true

require 'digest'
require 'shopify_liquid_simulator/html'

module ShopifyLiquidSimulator
  module Tags
    # {% style %}: https://shopify.dev/docs/api/liquid/tags/style
    class Style < Liquid::Block
      def render_to_output_buffer(context, output)
        output << '<style data-shopify>'
        super
        output << '</style>'
      end
    end

    # {% schema %}, {% javascript %} and {% stylesheet %} print nothing where
    # they stand, and Liquid inside them isn't rendered.
    class Discarded < Liquid::Raw
      def render_to_output_buffer(_context, output)
        output
      end
    end

    # {% layout 'name' %} / {% layout none %}. The host reads registers[:layout]:
    # a String, or false for no layout.
    class Layout < Liquid::Tag
      def initialize(tag_name, markup, parse_context)
        super
        @none = markup.strip == 'none'
        @name = parse_expression(markup.strip) unless @none
      end

      def render_to_output_buffer(context, output)
        context.registers.static[:layout] = @none ? false : context.evaluate(@name)
        output
      end
    end

    # {% partial 'name' %}: the body is rendered with the page. Refreshing it
    # from JavaScript needs Shopify's partial-rendering API, which isn't simulated.
    class Partial < Liquid::Block
      def render_to_output_buffer(context, output)
        ShopifyLiquidSimulator.unsupported(context, 'tag', 'partial (refresh from JavaScript)')
        super
      end
    end
  end
end

require 'shopify_liquid_simulator/tags/form'
require 'shopify_liquid_simulator/tags/paginate'

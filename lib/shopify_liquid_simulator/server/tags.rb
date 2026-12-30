# frozen_string_literal: true

module ShopifyLiquidSimulator
  class Server
    # The tags that need a theme directory. The page that is being rendered is registers[:page].
    module ThemeTags
      # {% section 'name' %}
      class Section < Liquid::Tag
        def initialize(tag_name, markup, parse_context)
          super
          @name = parse_expression(markup.strip)
        end

        def render_to_output_buffer(context, output)
          output << context.registers[:page].static_section(context.evaluate(@name).to_s)
        end
      end

      # {% sections 'group' %}
      class Sections < Section
        def render_to_output_buffer(context, output)
          output << context.registers[:page].section_group(context.evaluate(@name).to_s)
        end
      end

      # {% content_for 'blocks' %} and {% content_for 'block', type: '...', id: '...' %}
      class ContentFor < Liquid::Tag
        PARAMETER = /([\w.-]+)\s*:\s*(#{Liquid::QuotedFragment})/o

        def initialize(tag_name, markup, parse_context)
          super
          @kind = markup[/\A\s*(['"])(blocks?)\1/, 2] or
            raise Liquid::SyntaxError, "Syntax Error in 'content_for' - Valid syntax: content_for 'blocks' or content_for 'block', type:, id:"
          @params = markup.scan(PARAMETER).to_h { |name, value| [name, parse_expression(value)] }
        end

        def render_to_output_buffer(context, output)
          params = @params.transform_values { |value| context.evaluate(value) }
          page = context.registers[:page]
          output << (@kind == 'blocks' ? page.child_blocks(context, params) : page.static_block(context, params))
        end
      end

      # {% block 'name', parameter: value %}...{% endblock %}
      class Block < Liquid::Block
        PARAMETER = /([\w-]+)\s*:\s*(\[[^\]]*(?:\[[^\]]*\][^\]]*)*\]|#{Liquid::QuotedFragment})/o

        def initialize(tag_name, markup, parse_context)
          super
          @name = markup[/\A\s*(['"])(.+?)\1/, 2] or
            raise Liquid::SyntaxError, "Syntax Error in 'block' - Valid syntax: block 'name', parameter: value"
          @params = markup.scan(PARAMETER).to_h do |name, value|
            list = value[/\A\[(.*)\]\z/m, 1]
            [name, list ? list.scan(Liquid::QuotedFragment).map { |item| parse_expression(item) } : parse_expression(value)]
          end
        end

        def render_to_output_buffer(context, output)
          params = @params.transform_values do |value|
            value.is_a?(Array) ? value.map { |item| context.evaluate(item) } : context.evaluate(value)
          end
          output << context.registers[:page].template_block(context, @name, params, super(context, +''))
        end
      end

      ALL = { 'section' => Section, 'sections' => Sections, 'content_for' => ContentFor, 'block' => Block }.freeze
    end
  end
end

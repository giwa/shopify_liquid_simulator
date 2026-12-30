# frozen_string_literal: true

require 'cgi'

module ShopifyLiquidSimulator
  module HTML
    module_function

    def escape(value)
      CGI.escapeHTML(value.to_s)
    end

    # true renders as name="name", as Shopify does; nil and false leave it out.
    def attributes(attrs)
      attrs.filter_map do |name, value|
        next if value.nil? || value == false

        %( #{name}="#{escape(value == true ? name : value)}")
      end.join
    end

    def link(text, attrs)
      "<a#{attributes(attrs)}>#{text}</a>"
    end
  end
end

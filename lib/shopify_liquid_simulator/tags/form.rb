# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Tags
    # {% form 'type', object, return_to: ..., attribute: ... %}
    # https://shopify.dev/docs/api/liquid/tags/form
    class Form < Liquid::Block
      MULTIPART = { 'enctype' => 'multipart/form-data' }.freeze

      # type => [action, id, class, extra attributes]
      TYPES = {
        'activate_customer_password' => ['/account/activate'],
        'cart' => ['/cart', 'cart_form', 'shopify-cart-form', MULTIPART],
        'contact' => ['/contact#contact_form', 'contact_form', 'contact-form'],
        'create_customer' => ['/account', 'create_customer', nil, { 'data-login-with-shop-sign-up' => 'true' }],
        'currency' => ['/cart/update', 'currency_form', 'shopify-currency-form', MULTIPART],
        'customer' => ['/contact#contact_form', 'contact_form', 'contact-form'],
        'customer_address' => ['/account/addresses', 'address_form_new'],
        'customer_login' => ['/account/login', 'customer_login', nil, { 'data-login-with-shop-sign-in' => 'true' }],
        'guest_login' => ['/account/login', 'customer_login_guest'],
        'localization' => ['/localization', 'localization_form', 'shopify-localization-form', MULTIPART],
        'new_comment' => [nil, 'comment_form', 'comment-form'],
        'product' => ['/cart/add', 'product_form_', 'shopify-product-form', MULTIPART],
        'recover_customer_password' => ['/account/recover'],
        'reset_customer_password' => ['/account/reset'],
        'storefront_password' => ['/password', 'login_form', 'storefront-password-form']
      }.freeze

      SYNTAX = /\A\s*(#{Liquid::QuotedFragment})\s*(?:,\s*(#{Liquid::QuotedFragment})(?!\s*:))?/o

      def initialize(tag_name, markup, parse_context)
        super
        raise Liquid::SyntaxError, "Syntax Error in 'form' - Valid syntax: form 'type'[, object]" unless markup =~ SYNTAX

        @type = parse_expression(::Regexp.last_match(1))
        @object = parse_expression(::Regexp.last_match(2)) if ::Regexp.last_match(2)
        @params = markup.scan(Liquid::TagAttributes).to_h { |name, value| [name, parse_expression(value)] }
      end

      def render_to_output_buffer(context, output)
        type = context.evaluate(@type)
        raise Liquid::ArgumentError, "unknown form type '#{type}'" unless TYPES.key?(type)

        object = context.evaluate(@object)
        params = @params.transform_values { |value| context.evaluate(value) }
        return_to = params.delete('return_to')

        attrs, hidden, trailing = describe(type, object, context)
        hidden['return_to'] = return_to if return_to

        output << "<form#{HTML.attributes(attrs.merge(params))}>" << inputs(hidden)
        context.stack do
          context['form'] = form_object(type, attrs['id'], object, context)
          super(context, output)
        end
        output << inputs(trailing) << '</form>'
      end

      private

      # registers[:root] is the path of the page's language, such as /ja.
      def describe(type, object, context)
        action, id, css_class, extra = TYPES[type]
        action = "#{context.registers[:root]}#{action}"
        hidden = { 'form_type' => type, 'utf8' => '✓' }
        trailing = {}

        case type
        when 'product'
          id += field(object, 'id').to_s
          trailing['product-id'] = field(object, 'id')
        when 'guest_login'
          trailing['guest'] = 'true'
        when 'new_comment'
          action = "#{field(object, 'url')}/comments#comment_form"
        when 'customer_address'
          if (address_id = field(object, 'id'))
            action += "/#{address_id}"
            id = "address_form_#{address_id}"
            hidden['_method'] = 'put'
          end
        when 'localization', 'currency'
          hidden['_method'] = 'put' if type == 'localization'
          hidden['return_to'] = context.registers[:path] || context['request.path'] || '/'
        end

        attrs = { 'method' => 'post', 'action' => action, 'id' => id, 'accept-charset' => 'UTF-8', 'class' => css_class }
        [attrs.merge(extra || {}), hidden, trailing]
      end

      # The host passes the outcome of a submitted form as registers[:form]:
      # { 'form_type' =>, 'posted_successfully?' =>, 'errors' =>, plus any field values }.
      def form_object(type, id, object, context)
        posted = context.registers[:form]
        posted = nil unless posted && posted['form_type'] == type
        base = { 'id' => id, 'errors' => nil, 'posted_successfully?' => false }
        return base.merge(posted || {}) unless type == 'customer_address'

        # Shopify documents that an address form always counts as posted successfully.
        object_fields(object).merge(base, posted || {}, 'posted_successfully?' => true)
      end

      def object_fields(address)
        %w[first_name last_name company address1 address2 city province country zip phone].to_h { |name| [name, field(address, name)] }
      end

      def field(object, name)
        object[name] if object.respond_to?(:[]) && !object.is_a?(String)
      end

      def inputs(fields)
        fields.map { |name, value| %(<input type="hidden" name="#{name}" value="#{HTML.escape(value)}" />) }.join
      end
    end
  end
end

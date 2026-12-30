# frozen_string_literal: true

require 'digest'
require 'json'
require 'securerandom'

module ShopifyLiquidSimulator
  class Server
    # https://shopify.dev/docs/api/ajax/reference/cart
    class Cart
      # Shopify's error body: { status:, message:, description: }
      class Error < StandardError
        attr_reader :code, :body

        def initialize(code, message, description, status: code)
          super(description)
          @code = code
          @body = { 'status' => status, 'message' => message, 'description' => description }
        end
      end

      attr_reader :token, :lines, :attributes
      attr_accessor :note

      def initialize
        @token = SecureRandom.hex(16)
        @lines = []
        @attributes = {}
        @note = nil
      end

      # Returns the line. The same variant with the same properties shares one.
      def add(catalog, variant_id, quantity, properties)
        variant = catalog.variant(variant_id) || raise(Error.new(422, 'Cart Error', 'Cannot find variant'))
        product = variant.product
        raise Error.new(422, 'Cart Error', "The product '#{product.title}' is already sold out.") unless variant.available

        key = key_for(variant['id'], properties)
        line = @lines.find { |candidate| candidate['key'] == key }
        check_stock(variant, quantity)
        if line
          line['quantity'] += quantity
        else
          line = { 'key' => key, 'variant_id' => variant['id'], 'quantity' => quantity, 'properties' => properties }
          @lines.unshift(line)
        end
        line
      end

      # id is a variant id or a line's key, and position is 1-based.
      def change(catalog, id: nil, position: nil, quantity: nil, properties: nil)
        line = position ? (@lines[position - 1] if position.positive?) : find(id)
        unless line
          text = 'no valid id or line parameter'
          raise Error.new(400, text, text, status: 'bad_request')
        end

        set_quantity(catalog, line, quantity) if quantity
        set_properties(line, properties) if properties
      end

      # updates is { variant id or key => quantity }, or the quantities in the order of the lines.
      def update(catalog, updates)
        pairs = updates.is_a?(Array) ? @lines.dup.zip(updates).select(&:last) : updates.map { |id, quantity| [find(id) || id, quantity] }
        pairs.each do |line, quantity|
          if line.is_a?(Hash) then set_quantity(catalog, line, quantity.to_i)
          elsif catalog.variant(line).nil? then raise Error.new(404, 'Cannot find variant', 'Cannot find variant')
          elsif quantity.to_i.positive? then add(catalog, line, quantity.to_i, {})
          end
        end
      end

      def clear = @lines.clear

      private

      def find(id) = @lines.find { |line| [line['key'], line['variant_id'].to_s].include?(id.to_s) }

      def key_for(variant_id, properties) = "#{variant_id}:#{Digest::MD5.hexdigest(JSON.generate(properties))}"

      # A line that now equals another one is merged into it.
      def set_properties(line, properties)
        key = key_for(line['variant_id'], properties)
        twin = @lines.find { |other| other['key'] == key && !other.equal?(line) }
        line.merge!('key' => key, 'properties' => properties)
        return unless twin && @lines.include?(line)

        line['quantity'] += twin['quantity']
        @lines.delete_if { |other| other.equal?(twin) }
      end

      def set_quantity(catalog, line, quantity)
        return @lines.delete(line) unless quantity.positive?

        check_stock(catalog.variant(line['variant_id']), quantity - line['quantity'])
        line['quantity'] = quantity
      end

      def check_stock(variant, extra)
        return unless extra.positive? && variant['inventory_management'] == 'shopify' && variant['inventory_policy'] == 'deny'

        in_cart = @lines.sum { |line| line['variant_id'] == variant['id'] ? line['quantity'] : 0 }
        return if in_cart + extra <= variant['inventory_quantity']

        raise Error.new(422, 'Cart Error', "You can't add more #{variant.product.title} to the cart.")
      end
    end
  end
end

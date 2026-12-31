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
      attr_accessor :note, :discount_codes

      def initialize
        @token = SecureRandom.hex(16)
        @lines = []
        @attributes = {}
        @note = nil
        @discount_codes = []
      end

      # Returns the line. The same variant with the same properties and selling plan shares one.
      def add(catalog, variant_id, quantity, properties, plan = nil)
        variant = catalog.variant(variant_id) || raise(Error.new(422, 'Cart Error', 'Cannot find variant'))
        product = variant.product
        raise Error.new(422, 'Cart Error', "The product '#{product.title}' is already sold out.") unless variant.available

        plan = plan_for(variant, plan)
        key = key_for(variant['id'], properties, plan)
        line = @lines.find { |candidate| candidate['key'] == key }
        check_stock(variant, quantity)
        if line
          line['quantity'] += quantity
        else
          line = { 'key' => key, 'variant_id' => variant['id'], 'quantity' => quantity, 'properties' => properties,
                   'selling_plan' => plan }
          @lines.unshift(line)
        end
        line
      end

      # id is a variant id or a line's key, and position is 1-based. A plan, or '' for none, needs a position,
      # and makes a missing quantity 1.
      def change(catalog, id: nil, position: nil, quantity: nil, properties: nil, plan: nil)
        line = position ? (@lines[position - 1] if position.positive?) : find(id)
        unless line
          text = 'no valid id or line parameter'
          raise Error.new(400, text, text, status: 'bad_request')
        end

        if plan && position && quantity != 0
          plan = plan_for(catalog.variant(line['variant_id']), plan)
          quantity ||= 1
        else
          plan = line['selling_plan']
        end
        set_quantity(catalog, line, quantity) if quantity
        set_identity(line, properties || line['properties'], plan)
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

      def key_for(variant_id, properties, plan) = "#{variant_id}:#{Digest::MD5.hexdigest("#{JSON.generate(properties)}#{plan}")}"

      # The id of the plan if the variant is sold with it, or nil for a one-time purchase.
      def plan_for(variant, plan)
        allocations = variant.selling_plan_allocations
        if plan.to_s.empty?
          return unless variant['requires_selling_plan'] && allocations.any?

          raise Error.new(422, 'Cart Error', 'Variant can only be purchased with a selling plan')
        end
        allocation = variant.selling_plan_allocation(plan) || raise(Error.new(422, 'Cart Error', 'Cannot apply selling plan to variant'))
        allocation.selling_plan['id']
      end

      # A line that now equals another one is merged into it.
      def set_identity(line, properties, plan)
        key = key_for(line['variant_id'], properties, plan)
        twin = @lines.find { |other| other['key'] == key && !other.equal?(line) }
        line.merge!('key' => key, 'properties' => properties, 'selling_plan' => plan)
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

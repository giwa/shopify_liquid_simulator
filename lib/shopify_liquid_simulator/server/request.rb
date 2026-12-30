# frozen_string_literal: true

require 'json'
require 'securerandom'

module ShopifyLiquidSimulator
  class Server
    # A visitor, known by a cookie. Changes to the customer stay in the session, and never reach the data.
    class Session
      attr_reader :id, :cart
      attr_accessor :customer, :country

      def initialize
        @id = SecureRandom.hex(16)
        @cart = Cart.new
      end

      # The outcome of a submitted form, for the next page only.
      attr_writer :form

      def take_form = @form.tap { @form = nil }
    end

    # query is flat, as { name => text or [texts] }. params is the body, nested as in { 'items' => [{ 'id' => 1 }] }.
    class Request
      attr_reader :verb, :path, :query, :params, :host, :session, :root, :locale, :referer
      attr_accessor :tags

      def initialize(verb:, path:, host:, session:, locale:, root: '', query: {}, params: {}, headers: {})
        @verb = verb
        @path = path
        @host = host
        @session = session
        @locale = locale
        @root = root
        @query = query
        @params = params
        @headers = headers
        @tags = nil
        @referer = headers['referer']
      end

      def origin = "http://#{@host}"

      # Without the /ja of a page in another language.
      def route = @path.delete_prefix(@root).then { |route| route.empty? ? '/' : route }

      def json?
        @path.match?(/\.(js|json)\z/) || @headers['x-requested-with'] == 'XMLHttpRequest' ||
          @headers['accept'].to_s.match?(%r{\Aapplication/(json|javascript)})
      end

      # The same visitor looking at another page.
      def at(path, query) = Request.new(verb: 'GET', path: path, host: @host, session: @session, locale: @locale, root: @root, query: query)

      # [['a', '1'], ['a', '2']] => { 'a' => ['1', '2'] }
      def self.flat(pairs)
        pairs.group_by(&:first).transform_values { |list| list.size == 1 ? list[0][1] : list.map(&:last) }
      end

      # [['items[0][id]', '1'], ['updates[]', '2']] => { 'items' => [{ 'id' => '1' }], 'updates' => ['2'] }
      def self.nested(pairs)
        root = {}
        pairs.each do |name, value|
          keys = [name[/\A[^\[]+/], *name.scan(/\[([^\]]*)\]/).flatten]
          next if keys.first.nil?

          last = keys.pop
          target = keys.reduce(root) { |hash, key| hash[key.empty? ? hash.size.to_s : key].then { |found| found.is_a?(Hash) ? found : hash[key] = {} } }
          target[last.empty? ? target.size.to_s : last] = value
        end
        arrays(root, pairs)
      end

      # Hashes made from [] become lists. Numbers as keys, as in updates[123], stay keys, except in items[0].
      def self.arrays(root, pairs)
        lists = pairs.filter_map { |name, _| name[/\A([^\[]+)\[\]\z/, 1] }.uniq
        lists << 'items' if root['items'].is_a?(Hash) && root['items'].keys.all?(/\A\d+\z/)
        root.to_h { |name, value| [name, lists.include?(name) && value.is_a?(Hash) ? value.values : value] }
      end
      private_class_method :arrays
    end

    Response = Struct.new(:status, :headers, :body) do
      def self.html(body, status: 200) = new(status, { 'Content-Type' => 'text/html; charset=utf-8' }, body)
      def self.json(data, status: 200) = new(status, { 'Content-Type' => 'application/json; charset=utf-8' }, JSON.generate(data))
      def self.redirect(location) = new(302, { 'Location' => location }, '')
      def self.text(body, type: 'text/plain; charset=utf-8', status: 200) = new(status, { 'Content-Type' => type }, body)
    end
  end
end

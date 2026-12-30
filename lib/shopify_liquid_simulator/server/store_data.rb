# frozen_string_literal: true

require 'json'
require 'zlib'

module ShopifyLiquidSimulator
  class Server
    # The store's data: one JSON file per kind of object. docs/data-format.md describes them.
    # A file that the given directory lacks is taken from the sample data.
    class StoreData
      SAMPLE = File.expand_path('../../../sample_data', __dir__)
      LISTS = %w[products collections pages blogs menus customers gift_cards].freeze
      OBJECTS = %w[shop localization images metaobjects].freeze

      class Invalid < ArgumentError; end

      attr_reader :from_sample

      def initialize(directory = nil)
        raise Invalid, "#{directory} is not a directory" if directory && !Dir.exist?(directory)

        @directories = [directory, SAMPLE].compact
        @from_sample = []
        @data = (LISTS + OBJECTS).to_h { |name| [name, load(name)] }
        %w[products collections pages blogs menus].each { |name| check_handles(name) }
        @data['products'].each { |product| complete_product(product) }
        @data['blogs'].each { |blog| (blog['articles'] ||= []).each { |article| identify(article, "#{blog['handle']}/#{article['handle']}") } }
      end

      def [](name) = @data.fetch(name)

      # An image or video under files/ in the data directory.
      def file(name)
        @directories.each do |directory|
          root = File.join(File.realpath(directory), 'files')
          path = File.expand_path(name, root)
          return path if path.start_with?("#{root}/") && File.file?(path)
        end
        nil
      end

      def self.id_for(text) = Zlib.crc32(text) + 1_000_000_000

      private

      def load(name)
        directory = @directories.find { |candidate| File.file?(File.join(candidate, "#{name}.json")) }
        @from_sample << name if directory == SAMPLE
        value = JSON.parse(File.read(File.join(directory, "#{name}.json"), encoding: 'UTF-8'))
        expected = LISTS.include?(name) ? Array : Hash
        raise Invalid, "#{name}.json must contain #{expected == Array ? 'a list' : 'an object'}" unless value.is_a?(expected)

        value
      rescue JSON::ParserError => e
        raise Invalid, "#{name}.json is not valid JSON: #{e.message.lines.first.strip}"
      end

      def check_handles(name)
        @data[name].each_with_index do |item, index|
          raise Invalid, "#{name}.json: item #{index + 1} has no handle" unless item.is_a?(Hash) && item['handle'].is_a?(String)

          identify(item, "#{name}/#{item['handle']}")
        end
      end

      def identify(item, text) = item['id'] ||= self.class.id_for(text)

      def complete_product(product)
        product['options'] ||= ['Title']
        product['variants'] = [{ 'price' => product['price'] }] if (product['variants'] || []).empty?
        product['variants'].each do |variant|
          variant['options'] ||= ['Default Title']
          variant['title'] ||= variant['options'].join(' / ')
          identify(variant, "#{product['handle']}/#{variant['title']}")
          raise Invalid, "products.json: #{product['handle']} (#{variant['title']}) needs a price in cents, as a whole number" unless variant['price'].is_a?(Integer)

          next if variant.key?('available')

          variant['available'] = variant['inventory_policy'] == 'continue' || !variant['inventory_quantity']&.<=(0)
        end
        (product['images'] ||= []).each_with_index { |image, index| identify(image, "#{product['handle']}/image/#{index}") }
      end
    end
  end
end

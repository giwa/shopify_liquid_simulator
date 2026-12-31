# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'shopify_liquid_simulator/dump'
require 'shopify_liquid_simulator/server'

# The answers are made up, in the shape of the Admin API's schema. Nothing here talks to Shopify.
RSpec.describe ShopifyLiquidSimulator::Dump do
  def list(*nodes, more: nil) = { 'nodes' => nodes, 'pageInfo' => { 'hasNextPage' => !more.nil?, 'endCursor' => more } }

  def fields(*nodes) = { 'nodes' => nodes, 'pageInfo' => { 'hasNextPage' => false } }
  def image(name) = { 'url' => "https://cdn.shopify.com/s/files/1/0001/files/#{name}?v=1", 'altText' => 'Alt', 'width' => 800, 'height' => 600 }

  def product(number, handle, **more)
    { 'id' => "gid://shopify/Product/#{number}", 'legacyResourceId' => number.to_s, 'handle' => handle, 'title' => handle.capitalize,
      'vendor' => 'Maker', 'productType' => 'Hats', 'tags' => ['new'], 'descriptionHtml' => '<p>Warm</p>', 'templateSuffix' => '',
      'createdAt' => '2025-01-01T00:00:00Z', 'publishedAt' => '2025-01-02T00:00:00Z', 'isGiftCard' => false,
      'options' => [{ 'name' => 'Color', 'optionValues' => [{ 'name' => 'Red', 'swatch' => { 'color' => '#ff0000', 'image' => nil } }] }],
      'media' => fields({ 'id' => 'gid://shopify/MediaImage/9', 'mediaContentType' => 'IMAGE', 'image' => image('hat%20red.jpg') }),
      'metafields' => fields }.merge(more.transform_keys(&:to_s))
  end

  def variant(number, product, **more)
    { 'id' => "gid://shopify/ProductVariant/#{number}", 'legacyResourceId' => number.to_s, 'title' => 'Red', 'sku' => 'R', 'barcode' => nil,
      'price' => '19.99', 'compareAtPrice' => nil, 'taxable' => true, 'availableForSale' => true, 'inventoryQuantity' => 3,
      'inventoryPolicy' => 'DENY', 'product' => { 'id' => "gid://shopify/Product/#{product}" }, 'selectedOptions' => [{ 'value' => 'Red' }],
      'media' => { 'nodes' => [{ 'id' => 'gid://shopify/MediaImage/9' }] }, 'metafields' => fields,
      'inventoryItem' => { 'tracked' => true, 'requiresShipping' => true, 'measurement' => { 'weight' => { 'unit' => 'KILOGRAMS', 'value' => 0.25 } } } }
      .merge(more.transform_keys(&:to_s))
  end

  let(:reference) { { 'namespace' => 'custom', 'key' => 'match', 'type' => 'product_reference', 'jsonValue' => 'gid://shopify/Product/2' } }

  # [part of the query, variables that must match, answer]
  let(:answers) do
    [
      ['products(first: 10', { 'after' => nil }, { 'products' => list(product(1, 'hat', metafields: fields(reference)), more: 'page2') }],
      ['products(first: 10', { 'after' => 'page2' }, { 'products' => list(product(2, 'cap')) }],
      ['productVariants', {}, { 'productVariants' => list(variant(11, 1), variant(12, 2, price: '1200.0')) }],
      ['collections(', {}, { 'collections' => list({ 'id' => 'gid://shopify/Collection/5', 'legacyResourceId' => '5', 'handle' => 'winter',
                                                     'title' => 'Winter', 'descriptionHtml' => '', 'image' => nil, 'metafields' => fields }) }],
      ['collection(id', { 'id' => 'gid://shopify/Collection/5' },
       { 'collection' => { 'products' => list({ 'id' => 'gid://shopify/Product/2' }, { 'id' => 'gid://shopify/Product/404' }) } }],
      ['pages(', {}, { 'pages' => list({ 'id' => 'gid://shopify/Page/3', 'handle' => 'about', 'title' => 'About', 'body' => '<p>Us</p>' }) }],
      ['blogs(', {}, { 'blogs' => list({ 'id' => 'gid://shopify/Blog/4', 'handle' => 'news', 'title' => 'News' }) }],
      ['articles(', {}, { 'articles' => list({ 'id' => 'gid://shopify/Article/6', 'handle' => 'hello', 'title' => 'Hello', 'body' => 'Hi',
                                               'summary' => nil, 'tags' => [], 'publishedAt' => '2025-02-01', 'author' => { 'name' => 'Ed' },
                                               'blog' => { 'id' => 'gid://shopify/Blog/4' }, 'image' => nil }) }],
      ['menus(', {}, { 'menus' => list({ 'handle' => 'main-menu', 'title' => 'Main', 'items' => [
                                         { 'title' => 'Hats', 'url' => 'https://example.myshopify.com/collections/winter', 'items' => [] },
                                         { 'title' => 'Hat', 'url' => 'https://hats.example.com/products/hat', 'items' => [] },
                                         { 'title' => 'Elsewhere', 'url' => 'https://example.org/x', 'items' => nil }
                                       ] }) }],
      ['files(', {}, { 'files' => list({ 'id' => 'gid://shopify/MediaImage/8', 'image' => image('banner.jpg') }) }],
      ['metaobjectDefinitions', {}, { 'metaobjectDefinitions' => list({ 'type' => 'author' }) }],
      ['metaobjects(', { 'type' => 'author' },
       { 'metaobjects' => list({ 'id' => 'gid://shopify/Metaobject/7', 'type' => 'author', 'handle' => 'ed',
                                 'fields' => [{ 'key' => 'photo', 'type' => 'file_reference', 'jsonValue' => 'gid://shopify/MediaImage/8' }] }) }],
      ['query { shop {', {}, { 'shop' => { 'name' => 'Hat Shop', 'description' => nil, 'contactEmail' => 'shop@example.com', 'currencyCode' => 'JPY',
                                           'primaryDomain' => { 'host' => 'hats.example.com' },
                                           'billingAddress' => { 'country' => 'Japan', 'countryCodeV2' => 'JP' },
                                           'currencyFormats' => { 'moneyFormat' => '¥{{amount_no_decimals}}',
                                                                  'moneyWithCurrencyFormat' => '¥{{amount_no_decimals}} JPY' },
                                           'shopPolicies' => [{ 'type' => 'REFUND_POLICY', 'title' => 'Refunds', 'body' => 'No' }] },
                               'shopLocales' => [{ 'locale' => 'ja', 'name' => 'Japanese', 'primary' => true, 'published' => true },
                                                 { 'locale' => 'en', 'name' => 'English', 'primary' => false, 'published' => true }] }]
    ]
  end

  let(:execute) do
    lambda do |query, variables|
      answers.find { |part, wanted, _| query.include?(part) && wanted.all? { |name, value| variables[name] == value } }&.last ||
        raise("unexpected query #{query}")
    end
  end

  around { |example| Dir.mktmpdir { |directory| (@out = File.join(directory, 'data')) && example.run } }

  def dump(**options) = described_class.new(store: 'example.myshopify.com', out: @out, log: nil, execute: execute, **options).run
  def saved(name) = JSON.parse(File.read(File.join(@out, "#{name}.json")))

  it 'saves the store in the format that the server reads' do
    dump
    hat, cap = saved('products')
    expect(hat).to include('id' => 1, 'handle' => 'hat', 'options' => ['Color'], 'swatches' => { 'Red' => { 'color' => '#ff0000', 'image' => nil } },
                           'metafields' => { 'custom' => { 'match' => { 'type' => 'product_reference', 'value' => 'cap' } } })
    expect(hat['images']).to eq([{ 'src' => 'files/hat red.jpg', 'alt' => 'Alt', 'width' => 800, 'height' => 600 }])
    expect(hat['variants'].first).to include('id' => 11, 'price' => 1999, 'weight' => 250, 'inventory_policy' => 'deny', 'image' => 'files/hat red.jpg')
    expect(cap['variants'].first['price']).to eq(120_000)
    expect(saved('collections').first['products']).to eq(['cap'])
    expect(saved('menus').first['links'].map { |link| link['url'] }).to eq(['/collections/winter', '/products/hat', 'https://example.org/x'])
    expect(saved('localization')['available_countries']).to eq([{ 'iso_code' => 'JP', 'name' => 'Japan', 'currency' => 'JPY' }])
    expect(saved('metaobjects').dig('author', 'ed', 'photo', 'value', 'src')).to eq('files/banner.jpg')

    app = ShopifyLiquidSimulator::Server::App.new(theme: File.expand_path('../fixtures/theme', __dir__), data: @out)
    page = app.call(verb: 'GET', path: '/products/cap', host: 'shop.test')
    expect([page.status, page.body]).to match([200, include('<html lang="ja">', '¥1,200', 'src="//shop.test/cdn/shop/files/hat red.jpg')])
    expect(app.data.from_sample).to eq(%w[customers gift_cards discounts])
  end

  it 'never asks for customers, orders or comments, and never changes anything' do
    queries = [*described_class::LISTS.values, described_class::SHOP, described_class::COLLECTION_PRODUCTS, described_class::METAOBJECTS]
    expect(queries).to all(start_with('query').and(not_include('customer', 'orders', 'comments', 'mutation')))
    dump
    expect(Dir.children(@out)).not_to include('customers.json')
  end

  it 'downloads images when asked' do
    asked = []
    dump(images: true, download: ->(uri) { (asked << uri.host) && 'bytes' })
    expect(asked.uniq).to eq(['cdn.shopify.com'])
    expect(Dir.children(File.join(@out, 'files'))).to contain_exactly('hat red.jpg', 'banner.jpg')
  end

  it 'runs the Shopify CLI without allowing mutations' do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, 'answers.json'), JSON.generate(answers))
      command = File.join(directory, 'shopify')
      File.write(command, <<~RUBY)
        #!#{RbConfig.ruby}
        require 'json'
        File.open(File.join(__dir__, 'calls'), 'a') { |file| file.puts(ARGV.join(' ')) }
        option = ->(name) { ARGV[ARGV.index(name) + 1] }
        query = File.read(option.('--query-file'))
        variables = JSON.parse(File.read(option.('--variable-file')))
        answer = JSON.parse(File.read(File.join(__dir__, 'answers.json'))).find do |part, wanted, _|
          query.include?(part) && wanted.all? { |name, value| variables[name] == value }
        end
        File.write(option.('--output-file'), JSON.generate('data' => answer.last))
      RUBY
      File.chmod(0o755, command)
      path = ENV.fetch('PATH')
      ENV['PATH'] = "#{directory}:#{path}"
      dump(execute: nil)
      expect(saved('products').size).to eq(2)
      calls = File.readlines(File.join(directory, 'calls'))
      expect(calls).to all(start_with('store execute --store example.myshopify.com --json').and(not_include('--allow-mutations')))
    ensure
      ENV['PATH'] = path
    end
  end

  it 'explains a failed command' do
    Dir.mktmpdir do |directory|
      command = File.join(directory, 'shopify')
      File.write(command, "#!/bin/sh\necho 'not signed in'\nexit 1\n")
      File.chmod(0o755, command)
      path = ENV.fetch('PATH')
      ENV['PATH'] = "#{directory}:#{path}"
      expect { dump(execute: nil) }.to raise_error(described_class::Failed, /shopify store auth --store example.myshopify.com --scopes .*not signed in/m)
    ensure
      ENV['PATH'] = path
    end
  end

  it 'refuses a store that is not a domain' do
    expect { described_class.new(store: '--allow-mutations', out: @out) }.to raise_error(ArgumentError)
  end
end

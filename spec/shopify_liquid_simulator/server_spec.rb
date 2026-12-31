# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'shopify_liquid_simulator/server'

RSpec.describe ShopifyLiquidSimulator::Server::App do
  subject(:app) { described_class.new(theme: File.expand_path('../fixtures/theme', __dir__)) }

  let(:cookies) { {} }

  def request(verb, path, params = {}, headers = {})
    path, query = path.split('?', 2)
    response = app.call(verb: verb, path: path, host: 'shop.test', query: URI.decode_www_form(query.to_s), params: params,
                        headers: headers, cookies: cookies)
    name, value = response.headers['Set-Cookie'].split(';').first.split('=')
    cookies[name] = value
    response
  end

  def get(path, headers = {}) = request('GET', path, {}, headers)
  def json(verb, path, params = {}, headers = {}) = JSON.parse(request(verb, path, params, headers).body)
  def reported(kind) = app.report.to_a.select { |entry| entry['kind'] == kind }.map { |entry| entry['name'] }

  describe 'pages' do
    {
      '/' => 'Welcome to Sample Shop', '/collections' => 'Collections', '/collections/all' => 'Products', '/collections/wear' => 'Wear',
      '/collections/vendors?q=Sample+Wear' => 'Sample Wear', '/products/sample-mug' => 'Sample Mug',
      '/collections/wear/products/sample-tee' => 'Sample Tee', '/pages/about' => 'About us', '/pages/contact' => 'Contact',
      '/blogs/news' => 'News', '/blogs/news/first-post' => 'First post', '/cart' => 'Cart', '/search?q=mug' => '2 results for mug',
      '/policies/refund-policy' => 'Refund policy', '/account/login' => 'Log in', '/account/register' => 'Create account'
    }.each do |path, heading|
      it "renders #{path}" do
        response = get(path)
        expect([response.status, response.body[%r{<h1>(.*?)</h1>}, 1]]).to eq([200, heading])
        expect(reported('error')).to be_empty
      end
    end

    it 'renders the 404 template with status 404, and reports the route' do
      response = get('/nowhere')
      expect([response.status, response.body]).to match([404, include('Page not found')])
      expect(reported('route')).to eq(['GET /nowhere'])
    end

    it 'uses the alternate template of ?view, and its layout' do
      expect(get('/products/sample-mug?view=bare').body).to start_with('<div id="shopify-section-template--')
      expect(get('/products/sample-mug?view=../../config/x').body).to include('<!doctype html>')
    end

    it 'says so when the theme lacks a template' do
      expect(get('/password').body).to include('This theme has no template for this page')
      expect(reported('template')).to eq(['password'])
    end

    it 'renders a language under its own path, and falls back to the default texts' do
      body = get('/ja/products/sample-mug').body
      expect(body).to include('<html lang="ja">', 'カートに入れる', 'href="/ja/cart"', 'action="/ja/cart/add"', 'Footer from the schema locale')
      expect(get('/ja/cart').body).to include('Your cart is empty')
    end
  end

  # https://shopify.dev/docs/storefronts/themes/architecture/templates/json-templates
  describe 'sections and blocks' do
    let(:home) { get('/').body }

    it 'renders blocks in order, nested and static ones too, and leaves out disabled ones' do
      expect(home.scan(%r{<p class="text">(.*?)</p>}).flatten).to eq(['First block', 'Nested block', 'Note: Default text'])
      expect(home).to include('<div id="shopify-block-first" class="shopify-block">')
    end

    it 'wraps sections as Shopify does' do
      expect(home).to match(/<header id="shopify-section-sections--\d+__header" class="shopify-section shopify-section-group-header-group site-header">/)
      expect(home).to match(/<div id="shopify-section-template--\d+__hero" class="shopify-section">/)
      expect(home).to include('<footer id="shopify-section-footer" class="shopify-section">')
      expect(get('/products/sample-mug').body).to include('<div id="product-page" class="page" data-kind="product">')
    end

    it 'reports app blocks and leaves a comment' do
      expect(home).to include('<!-- app block shopify://apps/reviews/blocks/stars/123 is not simulated -->')
      expect(reported('app block')).to eq(['shopify://apps/reviews/blocks/stars/123'])
    end

    # https://shopify.dev/docs/api/ajax/section-rendering
    it 'renders sections on their own' do
      id = home[/shopify-section-(template--\d+__hero)/, 1]
      expect(get("/?section_id=#{id}").body).to start_with(%(<div id="shopify-section-#{id}"))
      expect(get('/?section_id=nothing').status).to eq(404)
      expect(json('GET', "/?sections=footer,#{id},nothing")).to match('footer' => include('Footer from'), id => include('Welcome'), 'nothing' => nil)
    end
  end

  # https://shopify.dev/docs/api/ajax/reference/cart
  describe 'cart' do
    let(:red) { 100_101 }

    it 'adds items, and adds up the same variant with the same properties' do
      expect(json('POST', '/cart/add.js', { 'id' => red, 'quantity' => 2 })).to include('id' => red, 'quantity' => 2, 'line_price' => 3600)
      expect(json('POST', '/cart/add.js', { 'items' => [{ 'id' => red }, { 'id' => red, 'properties' => { 'Name' => 'Al' } }] })['items'].map { |i| i['quantity'] })
        .to eq([3, 1])
      expect(json('GET', '/cart.js')).to include('item_count' => 4, 'total_price' => 7200, 'currency' => 'USD', 'note' => nil)
    end

    it 'answers with the documented errors' do
      expect(json('POST', '/cart/add.js', { 'id' => 1 })).to eq('status' => 422, 'message' => 'Cart Error', 'description' => 'Cannot find variant')
      expect(json('POST', '/cart/add.js', { 'id' => 100_401 })['description']).to eq("The product 'Sample Lamp' is already sold out.")
      expect(json('POST', '/cart/add.js', { 'id' => red, 'quantity' => 11 })['description']).to eq("You can't add more Sample Mug to the cart.")
      expect(json('POST', '/cart/change.js', { 'line' => 1, 'quantity' => 1 }))
        .to eq('status' => 'bad_request', 'message' => 'no valid id or line parameter', 'description' => 'no valid id or line parameter')
      expect(request('POST', '/cart/update.js', { 'updates' => { '1' => 1 } }).status).to eq(404)
    end

    it 'changes, updates and clears' do
      request('POST', '/cart/add.js', { 'items' => [{ 'id' => red }, { 'id' => 100_201 }] })
      key = json('GET', '/cart.js')['items'].last['key']
      expect(json('POST', '/cart/change.js', { 'id' => key, 'quantity' => 5 })['item_count']).to eq(6)
      expect(json('POST', '/cart/change.js', { 'line' => 1, 'quantity' => 0 })['items'].map { |item| item['variant_id'] }).to eq([red])
      updated = json('POST', '/cart/update.js', { 'updates' => { red.to_s => 1, '100202' => 2 }, 'note' => 'Hi', 'attributes' => { 'Gift' => 'Yes' } })
      expect(updated).to include('item_count' => 3, 'note' => 'Hi', 'attributes' => { 'Gift' => 'Yes' })
      expect(json('POST', '/cart/update.js', { 'updates' => [0, 4] })['items'].map { |item| item['quantity'] }).to eq([4])
      expect(json('POST', '/cart/clear.js')).to include('item_count' => 0, 'note' => 'Hi')
    end

    it 'renders sections of the page that asked, or of sections_url' do
      result = json('POST', '/cart/add.js', { 'id' => red, 'sections' => 'main-cart,nothing' }, { 'referer' => 'http://shop.test/cart' })
      expect(result['sections']).to match('main-cart' => include('Sample Mug - Red'), 'nothing' => nil)
      expect(request('POST', '/cart/add.js', { 'id' => red, 'sections' => 'main-cart', 'sections_url' => 'https://example.com' }).status).to eq(400)
    end

    it 'redirects a plain form, but only within the site' do
      expect(request('POST', '/cart/add', { 'id' => red.to_s }).headers['Location']).to eq('/cart')
      expect(request('POST', '/cart/add', { 'id' => red.to_s, 'return_to' => '/pages/about' }).headers['Location']).to eq('/pages/about')
      expect(request('POST', '/cart/add', { 'id' => red.to_s, 'return_to' => '//example.com' }).headers['Location']).to eq('/cart')
    end

    it 'gives a line a new key when its properties change, and merges equal lines' do
      add = ->(name) { json('POST', '/cart/add.js', { 'id' => red, 'properties' => { 'Name' => name } }) }
      lines = ->(cart) { cart['items'].map { |item| [item['properties']['Name'], item['quantity']] } }
      add.call('A')
      expect(lines.call(json('POST', '/cart/change.js', { 'line' => 1, 'properties' => { 'Name' => 'B' } }))).to eq([['B', 1]])
      add.call('A')
      expect(lines.call(json('GET', '/cart.js'))).to eq([['A', 1], ['B', 1]])
      expect(lines.call(json('POST', '/cart/change.js', { 'line' => 1, 'properties' => { 'Name' => 'B' } }))).to eq([['B', 2]])
    end

    it 'belongs to a session' do
      request('POST', '/cart/add.js', { 'id' => red })
      cookies.clear
      expect(json('GET', '/cart.js')['item_count']).to eq(0)
    end
  end

  describe 'products' do
    # https://shopify.dev/docs/api/ajax/reference/product
    it 'serves a product as JSON' do
      product = json('GET', '/products/sample-tee.js')
      expect(product).to include('title' => 'Sample Tee', 'price' => 2500, 'price_max' => 2700, 'price_varies' => true, 'available' => true,
                                 'options' => [{ 'name' => 'Size', 'position' => 1, 'values' => %w[S M L] },
                                               { 'name' => 'Color', 'position' => 2, 'values' => %w[Green Black] }])
      expect(product['images']).to eq(['//shop.test/cdn/shop/files/tee.svg'])
      expect(product['variants'].first).to include('option1' => 'S', 'option2' => 'Green', 'public_title' => 'S / Green')
      expect(get('/products/nothing.js').status).to eq(404)
    end

    it 'selects the variant of the URL' do
      expect(get('/products/sample-mug?variant=100102').body).to include('<option value="100102" selected disabled>')
    end

    it 'sorts, filters and paginates a collection' do
      titles = ->(path) { get(path).body.scan(%r{<span>(Sample .*?)</span>}).flatten }
      expect(titles.call('/collections/all?sort_by=price-ascending')).to eq(['Sample Notebook', 'Sample Tote'])
      expect(titles.call('/collections/all?sort_by=price-ascending&page=3')).to eq(['Sample Tee', 'Sample Lamp'])
      expect(titles.call('/collections/all?filter.v.availability=0')).to eq(['Sample Mug', 'Sample Lamp'])
      expect(titles.call('/collections/all?filter.v.price.gte=50')).to eq(['Sample Lamp', 'Sample Poster'])
      expect(titles.call('/collections/all?filter.v.option.size=S&filter.v.option.size=M')).to eq(['Sample Tee'])
      expect(titles.call('/collections/all/paper')).to eq(['Sample Notebook', 'Sample Poster'])
      expect(titles.call('/collections/all/paper+nothing')).to eq([])
      expect(titles.call('/collections/all/paper+new')).to eq(['Sample Poster'])
    end

    it 'counts a filter value only where one variant passes all filters' do
      expect(get('/collections/all?filter.v.availability=1').body).to match(/data-param="filter.v.option.color">.*Red \(1\) Blue \(0\)/)
    end

    it 'suggests and recommends' do
      results = json('GET', '/search/suggest.json?q=mug&resources[type]=product,article')['resources']['results']
      expect([results['products'].map { |item| item['title'] }, results['products'].first['price']]).to eq([['Sample Mug'], '18.00'])
      expect(json('GET', '/recommendations/products.json?product_id=1001&limit=2')['products'].map { |item| item['handle'] })
        .to eq(%w[sample-tee sample-tote])
    end
  end

  describe 'customers and forms' do
    def log_in(password = 'password')
      request('POST', '/account/login', { 'customer' => { 'email' => 'taylor@example.com', 'password' => password } })
    end

    it 'keeps the account pages behind the login' do
      expect(get('/account').headers['Location']).to eq('/account/login')
      expect(log_in('wrong').headers['Location']).to eq('/account/login')
      expect(get('/account/login').body).to include('Incorrect email or password.')
      expect(log_in.headers['Location']).to eq('/account')
      expect(get('/account').body).to include('Hello Taylor')
      expect(get('/account/orders/6002').body).to include('2 × Sample Mug - Red: $36.00', '<p class="total">$41.00</p>')
      get('/account/logout')
      expect(get('/account').status).to eq(302)
    end

    it 'registers a customer and saves an address, for this session only' do
      request('POST', '/account', { 'customer' => { 'first_name' => 'Kim', 'email' => 'kim@example.com', 'password' => 'x' } })
      request('POST', '/account/addresses', { 'address' => { 'address1' => '2 Test Road' } })
      expect(get('/account/addresses').body).to include('2 Test Road')
      expect(app.data['customers'].map { |customer| customer['email'] }).not_to include('kim@example.com')
    end

    it 'shows the outcome of a contact form once' do
      headers = { 'referer' => 'http://shop.test/pages/contact' }
      response = request('POST', '/contact', { 'form_type' => 'contact', 'contact' => { 'email' => 'a@example.com' } }, headers)
      expect(response.headers['Location']).to eq('/pages/contact?contact_posted=true#contact_form')
      expect([get('/pages/contact').body, get('/pages/contact').body]).to match([include('Thank you'), not_include('Thank you')])
      request('POST', '/contact', { 'form_type' => 'contact', 'contact' => { 'email' => 'nonsense' } }, headers)
      expect(get('/pages/contact').body).to include('Email is invalid.', 'value="nonsense"')
    end

    it 'switches the language' do
      response = request('POST', '/localization', { 'language_code' => 'ja', 'return_to' => '/products/sample-mug' })
      expect(response.headers['Location']).to eq('/ja/products/sample-mug')
    end

    it 'is reset' do
      get('/__simulator__/login')
      request('POST', '/cart/add.js', { 'id' => 100_101 })
      expect(get('/__simulator__/reset').status).to eq(405)
      request('POST', '/__simulator__/reset')
      expect([json('GET', '/cart.js')['item_count'], get('/account').status]).to eq([0, 302])
    end
  end

  describe 'files' do
    it 'serves assets, and renders the ones with Liquid' do
      expect(get('/cdn/shop/t/1/assets/theme.css').body).to include('--accent: #884422;', '--accent-dark: #5f3018;')
      expect(get('/cdn/shop/t/1/assets/theme.js').headers['Content-Type']).to eq('text/javascript; charset=utf-8')
      expect(get('/cdn/shop/t/1/compiled_assets/styles.css').body).to include('nav { display: flex')
    end

    it 'stays inside its directories' do
      expect(get('/cdn/shop/t/1/assets/../config/settings_data.json').status).to eq(404)
      expect(get('/cdn/shop/t/1/assets/%2e%2e/%2e%2e/%2e%2e/spec_helper.rb').status).to eq(404)
      expect(get('/cdn/shop/files/..%2f..%2f..%2fGemfile').body).to include('<svg')
    end

    it 'stands in for a missing image, and reports it' do
      expect(get('/cdn/shop/files/none.jpg?width=300').body).to include('width="300" height="300"', 'none.jpg')
      expect(reported('image')).to eq(['files/none.jpg'])
    end
  end

  describe 'a theme with gaps' do
    around { |example| Dir.mktmpdir { |directory| (@theme = directory) && example.run } }

    subject(:app) { described_class.new(theme: @theme) }

    def theme(files)
      files.each do |name, content|
        path = File.join(@theme, name)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, content)
      end
    end

    it 'reports what is unknown, and never leaves it silently blank' do
      theme('layout/theme.liquid' => '{{ content_for_layout }}', 'templates/index.liquid' => <<~LIQUID, 'snippets/broken.liquid' => '{% nonsense %}')
        {{ 'a' | made_up_filter }}|{{ scripts }}|{% render 'missing' %}|{% render 'broken' %}|{% section 'none' %}|{{ 'nope' | t }}
      LIQUID
      body = get('/').body
      expect(body).to include('Could not find asset snippets/missing.liquid', "Unknown tag 'nonsense'", 'Could not find section sections/none.liquid',
                              'Translation missing: en.nope')
      expect(reported('filter')).to eq(['made_up_filter'])
      expect(reported('object')).to include('scripts')
      expect(reported('translation')).to eq(['nope'])
      expect(reported('error').size).to eq(3)
    end

    it 'reports a documented property that the data lacks' do
      theme('layout/theme.liquid' => '{{ content_for_layout }}', 'templates/article.liquid' => '{{ article.comments.first.updated_at }}{{ article.nonsense }}')
      get('/blogs/news/first-post')
      expect(reported('object')).to eq(['comment.updated_at'])
    end

    # https://shopify.dev/docs/api/liquid/objects/images
    it 'finds an image by its name' do
      theme('layout/theme.liquid' => '{{ content_for_layout }}',
            'templates/index.liquid' => "{{ images['banner.svg'].src }} {{ images['banner.svg'].alt }} [{{ images['nothing.png'].src }}]")
      expect(get('/').body).to eq('files/banner.svg Banner []')
      expect(reported('error')).to be_empty
    end

    # https://shopify.dev/docs/api/liquid/tags/block
    it 'renders a block from a template with parameters and content' do
      theme('layout/theme.liquid' => '{{ content_for_layout }}',
            'templates/index.liquid' => "{% block 'button', variant: 'primary', tags: ['a', 'b'] %}Add {% block 'icon' %}{% endblock %}{% endblock %}",
            'blocks/icon.liquid' => '*{% schema %}{ "name": "Icon", "tag": null }{% endschema %}',
            'blocks/button.liquid' => '{{ content }} {{ variant }} {{ block.settings.variant }} {{ tags | join: "+" }}' \
                                      '{% schema %}{ "tag": null, "settings": [{ "type": "text", "id": "variant" }] }{% endschema %}')
      expect(get('/').body).to eq('Add * primary primary a+b')
    end

    it 'gives blocks the closest product' do
      theme('layout/theme.liquid' => '{{ content_for_layout }}', 'templates/index.liquid' => "{% section 'list' %}",
            'config/settings_data.json' => '{ "current": { "sections": { "list": { "type": "list", "blocks": { "t": { "type": "title", ' \
                                           '"settings": { "text": "{{ closest.product.title }}!" } } }, "block_order": ["t"] } } } }',
            'sections/list.liquid' => "{% assign product = all_products['sample-tote'] %}{% content_for 'blocks', closest.product: product %}",
            'blocks/title.liquid' => '{{ block.settings.text }}{% schema %}{ "tag": null, "settings": [{ "type": "text", "id": "text" }] }{% endschema %}')
      expect(get('/').body).to include('Sample Tote!')
    end
  end

  describe 'a data directory' do
    it 'replaces the sample data file by file' do
      Dir.mktmpdir do |directory|
        File.write(File.join(directory, 'products.json'), '[{ "handle": "hat", "title": "Hat", "price": 990 }]')
        app = described_class.new(theme: File.expand_path('../fixtures/theme', __dir__), data: directory)
        response = app.call(verb: 'GET', path: '/products/hat.js', host: 'shop.test')
        expect(JSON.parse(response.body)).to include('title' => 'Hat', 'price' => 990, 'available' => true)
        expect(app.data.from_sample).to include('customers', 'shop').and not_include('products')
      end
    end

    it 'says what is wrong with a file' do
      { '{' => /products.json is not valid JSON/, '{}' => /must contain a list/, '[{}]' => /item 1 has no handle/,
        '[{ "handle": "hat", "price": "9.90" }]' => /hat \(Default Title\) needs a price in cents/ }.each do |content, message|
        Dir.mktmpdir do |directory|
          File.write(File.join(directory, 'products.json'), content)
          expect { ShopifyLiquidSimulator::Server::StoreData.new(directory) }.to raise_error(ShopifyLiquidSimulator::Server::StoreData::Invalid, message)
        end
      end
    end
  end
end

RSpec.describe ShopifyLiquidSimulator::Server do
  it 'takes a POST without Content-Length as one with an empty body' do
    server = described_class.new(theme: File.expand_path('../fixtures/theme', __dir__), port: 0).start
    answers = %w[/__simulator__/reset /cart/clear.js /cart/add.js].map do |path|
      TCPSocket.open('127.0.0.1', URI(server.url).port) do |socket|
        socket.write("POST #{path} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n")
        socket.read
      end
    end
    expect(answers.map { |answer| answer[/\AHTTP\S+ (\d+)/, 1] }).to eq(%w[200 200 422])
    expect(answers.first).to end_with('{"reset":true}')
  ensure
    server&.stop
  end
end

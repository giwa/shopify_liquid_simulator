# frozen_string_literal: true

require 'spec_helper'

# Behavior the reference describes in prose, or shows without an output.
RSpec.describe ShopifyLiquidSimulator do
  before { described_class.register_tags }

  def render(template, assigns = {}, registers = {})
    Liquid::Template.parse(template).render(assigns, registers: registers)
  end

  def with_snippets(snippets)
    provider = ShopifyLiquidSimulator::Render.snippet_provider
    ShopifyLiquidSimulator::Render.snippet_provider = snippets.method(:[])
    yield
  ensure
    ShopifyLiquidSimulator::Render.snippet_provider = provider
  end

  # https://shopify.dev/docs/api/liquid/tags/render
  describe 'what a rendered snippet can see' do
    def snippet(source, template, assigns = {}, registers = {})
      with_snippets('outer' => "{% render 'inner' %}", 'inner' => source) { render(template, assigns, registers) }
    end

    it 'sees global objects, also from a snippet inside a snippet' do
      assigns = { 'shop' => { 'name' => 'Mugs' }, 'settings' => { 'color' => 'red' }, 'cart' => { 'item_count' => 2 },
                  'request' => { 'page_type' => 'index' }, 'customer' => { 'email' => 'a@example.com' } }
      source = '{{ shop.name }} {{ settings.color }} {{ cart.item_count }} {{ request.page_type }} {{ customer.email }}'
      expect(snippet(source, "{% render 'outer' %}", assigns)).to eq('Mugs red 2 index a@example.com')
    end

    it 'sees the objects of its template and section' do
      expect(snippet('{{ product.title }} {{ section.id }}', "{% render 'inner' %}",
                     'product' => { 'title' => 'Mug' }, 'section' => { 'id' => 'main' })).to eq('Mug main')
    end

    it 'does not see variables made with assign or capture' do
      template = "{% assign a = 'A' %}{% capture b %}B{% endcapture %}{% render 'inner' %}"
      expect(snippet('[{{ a }}{{ b }}]', template)).to eq('[]')
    end

    it 'does not see an assigned variable that has the name of a global object' do
      expect(snippet('{{ product.title }}', "{% assign product = other %}{% render 'inner' %}",
                     'product' => { 'title' => 'Mug' }, 'other' => { 'title' => 'Hat' })).to eq('Mug')
    end

    it 'does not see other values passed to the template' do
      expect(snippet('[{{ note }}]', "{% render 'inner' %}", 'note' => 'x')).to eq('[]')
    end

    it 'sees the current page of a paginated global object' do
      template = "{% paginate collection.products by 1 %}{% render 'inner' %}{% endpaginate %}"
      expect(snippet('{{ collection.products | join }}', template, { 'collection' => { 'products' => %w[a b] } }, query: { 'page' => '2' }))
        .to eq('b')
    end

    it 'formats money with the shop\'s format' do
      shop = { 'shop' => { 'money_format' => '¥{{amount_no_decimals}}' } }
      source = '{{ 80000 | money_without_currency }} {{ 80000 | money }}'
      expect(render(source, shop)).to eq('800 ¥800')
      expect(snippet(source, "{% render 'inner' %}", shop)).to eq('800 ¥800')
    end
  end

  # https://shopify.dev/docs/storefronts/themes/architecture/sections/section-schema#render-app-blocks
  it 'reports an app block instead of rendering it' do
    skipped = []
    section = { 'section' => { 'blocks' => [{ 'type' => 'shopify://apps/reviews/blocks/stars/1' }, { 'type' => 'text' }] } }
    template = "{% for block in section.blocks %}{% if block.type == 'text' %}text{% else %}{% render block %}{% endif %}{% endfor %}"
    expect(render(template, section, { unsupported: ->(kind, name) { skipped << [kind, name] } }))
      .to eq('<!-- app block shopify://apps/reviews/blocks/stars/1 is not simulated -->text')
    expect(skipped).to eq([['app block', 'shopify://apps/reviews/blocks/stars/1']])
  end

  # https://shopify.dev/docs/storefronts/themes/architecture/locales/storefront-locale-files
  describe 'translate' do
    translations = {
      'blog' => { 'comment' => { 'email' => 'Your email' } },
      'layout' => { 'header' => {
        'hello_user' => 'Hello {{ first_name }} {{ last_name }}!',
        'announcement_bar_text' => 'Spend $50 and get <strong>FREE</strong> shipping',
        'announcement_bar_text_html' => 'Spend $50 and get <strong>FREE</strong> shipping'
      } },
      'customers' => { 'orders' => { 'order_count' => { 'one' => "You've made {{ count }} order with us",
                                                        'other' => "You've made {{ count }} orders with us" } } },
      'date_formats' => { 'month_and_year' => '%B %Y' }
    }

    {
      "{{ 'blog.comment.email' | t }}" => 'Your email',
      "{{ 'layout.header.hello_user' | translate: first_name: 'Jane', last_name: 'Doe' }}" => 'Hello Jane Doe!',
      "{{ 'layout.header.announcement_bar_text' | t }}" => 'Spend $50 and get &lt;strong&gt;FREE&lt;/strong&gt; shipping',
      "{{ 'layout.header.announcement_bar_text_html' | t }}" => 'Spend $50 and get <strong>FREE</strong> shipping',
      "{{ 'customers.orders.order_count' | t: count: 1 }}" => "You've made 1 order with us",
      "{{ 'customers.orders.order_count' | t: count: 12 }}" => "You've made 12 orders with us",
      "{{ '2026-12-10' | date: format: 'month_and_year' }}" => 'December 2026',
      "{{ '2026-12-10' | date: format: 'abbreviated_date' }}" => 'Dec 10, 2026'
    }.each do |template, expected|
      it("renders #{template}") { expect(render(template, {}, translations: translations)).to eq(expected) }
    end

    it 'shows and reports a missing key' do
      missing = []
      output = render("{{ 'blog.comment.email.x' | t }}", {}, translations: translations, unsupported: ->(*args) { missing << args })
      expect(output).to eq('Translation missing: en.blog.comment.email.x')
      expect(missing).to eq([['translation', 'blog.comment.email.x']])
    end
  end

  # https://help.shopify.com/manual/international/pricing/currency-formatting
  describe 'money formats' do
    {
      '{{amount}}' => '1,134.65', '{{amount_no_decimals}}' => '1,135', '{{amount_with_comma_separator}}' => '1.134,65',
      '{{amount_no_decimals_with_comma_separator}}' => '1.135', '{{amount_with_apostrophe_separator}}' => "1'134.65",
      '{{amount_no_decimals_with_space_separator}}' => '1 135', '{{amount_with_space_separator}}' => '1 134,65',
      '{{amount_with_period_and_space_separator}}' => '1 134.65'
    }.each do |format, expected|
      it("formats #{format}") { expect(render('{{ 113465 | money }}', 'shop' => { 'money_format' => format })).to eq(expected) }
    end

    it 'keeps decimals that are not zero' do
      expect(render('{{ 1050 | money_without_trailing_zeros }} {{ 100000 | money_without_trailing_zeros }}')).to eq('$10.50 $1,000')
    end
  end

  describe 'render' do
    it 'passes false and nil parameters as they are' do
      with_snippets('flag' => '{% if show %}shown{% else %}hidden{% endif %}{{ missing }}') do
        expect(render("{% render 'flag', show: false, missing: nothing %}")).to eq('hidden')
      end
    end

    it 'names the snippet file it cannot find' do
      with_snippets({}) { expect(render("{% render 'nope' %}")).to eq('Liquid error: Could not find asset snippets/nope.liquid') }
    end

    it 'does not allow include inside a rendered snippet' do
      with_snippets('outer' => "{% include 'inner' %}", 'inner' => 'x') do
        expect(render("{% render 'outer' %}")).to include('include usage is not allowed')
      end
    end
  end

  it 'lets an included snippet read and change outer variables' do
    with_snippets('counter' => '{% assign count = count | plus: 1 %}') do
      expect(render("{% assign count = 1 %}{% include 'counter' %}{{ count }}")).to eq('2')
    end
  end

  it 'prints nothing for schema, javascript and stylesheet, and leaves Liquid in them alone' do
    template = 'a{% schema %}{"name": "{{ x }}"}{% endschema %}' \
               '{% javascript %}{% nope %}{% endjavascript %}{% stylesheet %}.a {}{% endstylesheet %}b'
    expect(render(template)).to eq('ab')
  end

  it 'hands the layout choice to the host' do
    layouts = ["{% layout 'full-width' %}", '{% layout none %}'].map do |source|
      template = Liquid::Template.parse(source)
      template.render
      template.registers[:layout]
    end
    expect(layouts).to eq(['full-width', false])
  end

  describe 'form' do
    it 'exposes the result of a submitted form of the same type only' do
      result = { 'form_type' => 'contact', 'posted_successfully?' => true }
      template = %w[contact customer].map { |type| "{% form '#{type}' %}{{ form.posted_successfully? }}{% endform %}" }.join
      expect(render(template, {}, form: result).scan(/true(?=<)|false(?=<)/)).to eq(%w[true false])
    end

    it 'always counts an address form as posted successfully' do
      template = "{% form 'customer_address', customer.new_address %}{{ form.posted_successfully? }}{% endform %}"
      expect(render(template)).to include('true</form>')
    end

    it 'escapes attribute values' do
      expect(render("{% form 'contact', class: value %}{% endform %}",
                    'value' => '"><script>')).to include('class="&quot;&gt;&lt;script&gt;"')
    end
  end

  describe 'paginate' do
    products = (1..5).map { |n| { 'title' => "P#{n}" } }
    template = "{% paginate collection.products by 2 %}{% render 'list' %}{{ paginate.current_offset }}/{{ paginate.items }}" \
               '{{ paginate.next.url }}{% endpaginate %}{{ collection.products.size }}'

    it 'narrows the array for snippets too, keeps other parameters in links, and restores the array' do
      with_snippets('list' => '{% for p in collection.products %}{{ p.title }}{% endfor %}{{ collection.title }}') do
        context = Liquid::Context.build(
          static_environments: { 'collection' => { 'title' => 'All', 'products' => products } },
          registers: { query: { 'page' => '2', 'sort_by' => 'manual' }, path: '/collections/all' }
        )
        output = Liquid::Template.parse(template).render(context)
        expect(output).to eq('P3P4All2/5/collections/all?page=3&sort_by=manual5')
      end
    end
  end

  it 'gives each paginated setting a page parameter of its own' do
    paginate = ->(list) { "{% paginate #{list} by 1 %}{{ paginate.page_param }} {% endpaginate %}" }
    lists = %w[settings.a settings.b section.settings.a collection.products].map(&paginate).join
    names = %w[one two].flat_map { |id| render(lists, 'section' => { 'id' => id }).split }
    expect(names.uniq.size).to eq(7)
    expect(names.grep_v(/\Apage_\h{6}\z/)).to eq(%w[page page])
  end

  it 'leaves out the URL of an image that a collection lacks' do
    expect(render('{{ collection | collection_img_url }}{{ nil | collection_img_url }}', 'collection' => { 'title' => 'All' })).to eq('')
  end

  it 'keeps the scheme of an image in structured data' do
    images = %w[https://example.com/a.jpg //example.com/a.jpg].map do |src|
      product = { 'handle' => 'a', 'featured_image' => { 'src' => src }, 'variants' => [{ 'id' => 1 }] }
      JSON.parse(render('{{ product | structured_data }}', 'product' => product)[/\{.*\}/m])['image']
    end
    expect(images).to eq(['https://example.com/a.jpg?width=1920'] * 2)
  end

  it 'makes json safe inside a script element' do
    expect(render('{{ x | json }}', 'x' => '</script>&')).to eq('"\u003c\/script\u003e\u0026"')
  end

  it 'reports what it only stands in for' do
    seen = []
    output = render('{{ form | payment_button }}{{ form | payment_terms }}', {}, unsupported: ->(*args) { seen << args })
    expect(output).to include('Buy it now', '<!-- payment_terms is not simulated -->')
    expect(seen.map(&:last)).to eq(['payment_button (accelerated checkout)', 'payment_terms'])
  end

  # https://shopify.dev/docs/api/liquid/objects/color
  it 'returns a color from the filters that change one' do
    template = "{% assign dark = '#336699' | color_darken: 10 %}{{ dark }} {{ dark.red }} {{ dark.rgb }} {{ dark.alpha }}"
    expect(render(template)).to eq('#264d73 38 38 77 115 1.0')
  end

  # https://shopify.dev/docs/api/liquid/filters/image_url
  it 'limits the size of image_url, and notes a missing one' do
    seen = []
    expect(render("{{ 'files/a.jpg' | image_url }}", {}, { unsupported: ->(*what) { seen << what } })).to end_with('/cdn/shop/files/a.jpg')
    expect(seen.first).to eq(['filter', 'image_url without width or height (an error, according to the reference)'])
    expect(render("{{ 'files/a.jpg' | image_url: width: 5761 }}")).to include('at most 5760')
  end
end

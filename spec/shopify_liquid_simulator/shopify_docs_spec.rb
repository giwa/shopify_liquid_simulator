# frozen_string_literal: true

require 'spec_helper'
require 'yaml'

# Every example is copied from https://shopify.dev/docs/api/liquid/<page>, with
# the output Shopify publishes for it. The store data below is what those
# outputs imply. File versions (?v=) and fingerprints are Shopify's own, so
# they are dropped from both sides, as is whitespace between lines.
#
# Left out of the fixture, because the published output can't be produced from
# the reference alone: Shopify's own artwork (placeholder_svg_tag,
# payment_type_svg_tag), checkout scripts (payment_button), blake3,
# currency_selector, the product JSON (json), and a font_modify example that
# depends on which variants Shopify's font library has.
RSpec.describe 'Examples from the Shopify Liquid reference' do
  potion_image = { 'src' => 'files/science-beakers-blue-light-new.jpg?v=1683744744', 'width' => 1850, 'height' => 1233 }
  product = {
    'id' => 6_786_188_247_105, 'title' => 'Health potion', 'handle' => 'health-potion', 'url' => '/products/health-potion',
    'price' => 1000, 'featured_image' => potion_image, 'images' => [potion_image], 'options' => [], 'selected_variant' => nil,
    'variants' => [{ 'weight' => 200, 'weight_unit' => 'g', 'unit_price' => 5000,
                     'unit_price_measurement' => { 'reference_value' => 1, 'reference_unit' => 'kg' } }]
  }
  titles = ['Blue Mountain Flower', 'Charcoal', 'Crocodile tears', 'Dandelion milk', 'Draught of Immortality']
  font = { 'family' => 'Assistant', 'weight' => 400, 'style' => 'normal' }
  tags = %w[extra-potent fresh healing ingredients]
  bloodroot = { 'id' => 1, 'variants' => [{ 'id' => 39_888_235_757_633 }] }
  crocodile = {
    'title' => 'Crocodile tears', 'handle' => 'crocodile-tears', 'url' => '/products/crocodile-tears', 'description' => '',
    'vendor' => "Polina's Potent Potions", 'type' => '',
    'featured_image' => { 'src' => 'products/amber-beard-oil-bottle.jpg?v=1650642958' },
    'variants' => [{ 'id' => 39_888_242_344_001, 'price' => 5600, 'available' => false }]
  }

  poster = { 'src' => 'products/4edc28a708b7405093a927cebe794f1a.thumbnail.0000000.jpg?v=1' }
  video_url = lambda do |id|
    "//polinas-potent-potions.myshopify.com/cdn/shop/videos/c/vp/#{id}/#{id}.HD-1080p-7.2Mbps.mp4?v=0"
  end
  external_video = { 'media_type' => 'external_video', 'host' => 'youtube', 'external_id' => 'vj01PAffOac', 'alt' => 'Potion beats' }
  video = { 'media_type' => 'video', 'alt' => 'Potion beats', 'preview_image' => poster,
            'sources' => [{ 'url' => video_url.call('4edc28a708b7405093a927cebe794f1a'), 'mime_type' => 'video/mp4' }] }
  model = { 'media_type' => 'model', 'id' => 22_064_203_137_089, 'alt' => 'Potion bottle',
            'preview_image' => { 'src' => 'products/WaterBottle.jpg?v=1' },
            'sources' => [{ 'url' => '//polinas-potent-potions.myshopify.com/cdn/shop/3d/models/o/eb9388299ce0557c/WaterBottle.glb?v=0' }] }
  product_with_video = { 'product' => product.merge('media' => [external_video, video]) }

  metafield = ->(type, value) { { 'type' => type, 'value' => value } }
  measurement = ->(type, value, unit) { metafield.call(type, { 'value' => value, 'unit' => unit }) }
  linked = ->(type, title, url) { metafield.call(type, { 'title' => title, 'url' => url }) }
  spinach = { 'name' => 'Spinach' }
  metafields = {
    'details' => {
      'scale_width' => measurement.call('dimension', 3.0, 'cm'), 'milk_container_volume' => measurement.call('volume', 500.0, 'mL'),
      'chamomile_base_weight' => measurement.call('weight', 50.0, 'g'), 'potion_color' => metafield.call('color', '#ff0000'),
      'price_per_ml' => metafield.call('money', 10), 'rating' => metafield.call('rating', { 'value' => '4.5', 'scale_max' => '5.0' })
    },
    'information' => {
      'seasonal' => metafield.call('boolean', false), 'expiry' => metafield.call('date', '2040-01-01'),
      'brew_date' => metafield.call('date_time', '2022-06-22T13:00:00Z'),
      'related_collection' => linked.call('collection_reference', 'Sale potions', '/collections/sale-potions'),
      'dosage' => linked.call('page_reference', 'Potion dosages', '/pages/potion-dosages'),
      'related_product' => linked.call('product_reference', 'Dried chamomile', '/products/dried-chamomile'),
      'best_seller' => linked.call('variant_reference', 'S / Medium', '/products/health-potion?variant=39897499762753'),
      'burn_temperature' => metafield.call('json', { 'temperature' => '700', 'unit' => 'degrees', 'scale' => 'Fahrenheit' }),
      'shipping' => metafield.call('multi_line_text_field', 'All health potions are made to order, so it might take up to 2 weeks before ' \
                                                            "your order can be shipped.\n\nThanks for your patience!"),
      'salinity' => metafield.call('number_decimal', 8.4), 'doses_per_day' => metafield.call('number_integer', 3),
      'directions' => metafield.call('single_line_text_field', 'Take with a meal.'),
      'health' => metafield.call('url', 'https://www.canada.ca/en/health-canada/services/food-nutrition/legislation-guidelines/' \
                                        'acts-regulations/canada-food-drugs.html'),
      'rich_description' => metafield.call('rich_text_field', { 'type' => 'root', 'children' => [
                                             { 'type' => 'heading', 'level' => 3, 'children' => [
                                               { 'type' => 'text', 'value' => "Are you low on health? Well we've got the potion just for you!" }
                                             ] },
                                             { 'type' => 'paragraph', 'children' => [
                                               { 'type' => 'text', 'value' => 'Just need a top up? Almost dead? In between? No need to worry' \
                                                                              "\u00A0because we have a range of sizes and strengths!" }
                                             ] }
                                           ] }),
      'promo_image' => metafield.call('file_reference', { 'src' => 'files/potions-header.png?v=1650325393' }),
      'promo_video' => metafield.call('file_reference', {
                                        'media_type' => 'video',
                                        'sources' => [{ 'url' => video_url.call('4733c31cd9d744f6994f61458fda85e6'),
                                                        'mime_type' => 'video/mp4' }],
                                        'preview_image' => { 'src' => 'files/preview_images/4733c31cd9d744f6994f61458fda85e6.thumbnail.0000000.jpg' }
                                      }),
      'disclaimers' => metafield.call('file_reference', {
                                        'url' => 'files/disclaimer.pdf',
                                        'preview_image' => { 'src' => 'files/preview_images/document-7f23220eb4be7eeaa6e225738b97d943f22e7' \
                                                                      '4367cd2d7544fc3b37fb36acd71.png' }
                                      }),
      'ingredients' => metafield.call('list.metaobject_reference', [spinach, { 'name' => 'Kale' }, { 'name' => 'Mushrooms' }]),
      'primary_ingredient' => metafield.call('metaobject_reference', spinach),
      'pickup_locations' => metafield.call('list.single_line_text_field', %w[Ottawa Toronto Montreal Vancouver])
    }
  }

  store = {
    'theme' => { 'id' => 4 },
    'shop' => {
      'permanent_domain' => 'polinas-potent-potions.myshopify.com', 'money_with_currency_format' => '${{amount}} CAD', 'currency' => 'CAD',
      'enabled_payment_types' => %w[visa master american_express paypal diners_club discover],
      'address' => { 'name' => "Polina's Potions, LLC", 'address1' => '150 Elgin Street', 'address2' => '8th floor', 'city' => 'Ottawa',
                     'province_code' => 'ON', 'zip' => 'K2P 1L4', 'country' => 'Canada' }
    },
    'request' => { 'path' => '/services/liquid_rendering/resource' }, 'routes' => { 'root_url' => '/' },
    'product' => product,
    'article' => { 'url' => '/blogs/potion-notions/how-to-tell-if-you-have-run-out-of-invisibility-potion',
                   'created_at' => '2022-04-14 16:56:02 -0400', 'image' => { 'src' => 'articles/beakers-for-science-with-water.jpg?v=1' } },
    'collection' => { 'url' => '/collections/sale-potions', 'handle' => 'sale-potions', 'all_tags' => tags,
                      'image' => { 'src' => 'collections/sale-written-in-lights.jpg?v=1' },
                      'products' => [{ 'title' => 'Draught of Immortality', 'url' => '/products/draught-of-immortality' },
                                     { 'title' => 'Glacier ice' }, {}, {}] },
    'cart' => { 'item_count' => 2, 'items' => [{ 'product_id' => 1, 'variant_id' => 39_888_235_757_633, 'quantity' => 1 }] },
    'all_products' => { 'bloodroot-whole' => bloodroot },
    'customer' => { 'default_address' => { 'first_name' => 'Cornelius', 'last_name' => 'Potionmaker', 'address1' => '12 Phoenix Feather Alley',
                                           'address2' => '1', 'city' => 'Calgary', 'province_code' => 'AB', 'zip' => 'T1X 0L4',
                                           'country' => { 'name' => 'Canada' } }, 'new_address' => {} },
    'images' => { 'potions-header.png' => { 'src' => 'files/potions-header.png?v=1650325393', 'width' => 4460, 'height' => 2569,
                                            'presentation' => { 'focal_point' => { 'x' => 1.9231, 'y' => 9.7917 } } } },
    'search' => { 'terms' => 'love', 'results' => [{ 'object_type' => 'product', 'description' => 'This is a love potion.' }] },
    'settings' => { 'type_header_font' => font, 'type_body_font' => font, 'colors_accent_1' => '#121212' }
  }

  # What an example shows about the store, where it differs from the above.
  overrides = {
    'structured_data' => { 'product' => crocodile },
    'paginate' => { 'collection' => { 'products' => titles.map { |title| { 'title' => title } } + Array.new(14) { {} } } },
    'standard_event_data' => { 'cart' => { 'item_count' => 0 }, 'collection' => { 'id' => nil, 'handle' => 'all', 'products_count' => 19 } }
  }
  %w[link_to_tag link_to_add_tag link_to_remove_tag highlight_active_tag].each do |name|
    overrides[name] = { 'collection' => { 'url' => '/services/liquid_rendering', 'all_tags' => tags } }
  end
  %w[external_video_tag external_video_url media_tag video_tag].each { |name| overrides[name] = product_with_video }
  overrides['model_viewer_tag'] = { 'product' => product.merge('media' => [model]) }
  %w[metafield_tag metafield_text].each { |name| overrides[name] = { 'product' => product.merge('metafields' => metafields) } }
  overrides['highlight_active_tag']['current_tags'] = ['extra-potent']

  def comparable(html)
    html.gsub(/([?&])(amp;)?v=\d+(&(amp;)?)?/) { Regexp.last_match(3) ? Regexp.last_match(1) : '' }
        .gsub(/([_-])[0-9a-f]{8}(?=\.(js|svg))|(?<=_n4)\.[0-9a-f]{40}/, '')
        .gsub(/\s+/, ' ').gsub(/> (?=<)/, '>').strip
  end

  before { ShopifyLiquidSimulator.register_tags }

  registers = {
    asset_provider: { 'icon.svg' => '<svg xmlns="http://www.w3.org/2000/svg"/>' }.method(:[]),
    translations: { 'date_formats' => { 'month_day_year' => '%B %d, %Y' } }
  }

  YAML.load_file(File.join(__dir__, '../fixtures/shopify_docs.yml')).group_by { |example| example['page'] }.each do |page, examples|
    describe page do
      examples.each do |example|
        it example['liquid'].lines.map(&:strip).join(' ')[0, 100] do
          assigns = store.merge(overrides.fetch(example['name'], {}))
          output = Liquid::Template.parse(example['liquid']).render(assigns, registers: registers)
          actual = comparable(output)
          expected = comparable(example['output'])
          # The published paginate output has line breaks that {%- removes.
          actual, expected = [actual, expected].map { |html| html.delete(' ') } if page == 'tags/paginate'
          expect(actual).to eq(expected)
        end
      end
    end
  end
end

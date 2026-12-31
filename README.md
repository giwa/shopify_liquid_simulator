# Shopify Liquid Simulator

Shopify Liquid Simulator adds Shopify's own Liquid tags and filters to the [liquid](https://github.com/Shopify/liquid) gem, so that you can test theme code without a Shopify store. It can also [run a whole theme on localhost](#run-a-theme-on-localhost) with mock data.

## Installation

```ruby
gem 'shopify_liquid_simulator'
```

It needs Ruby 3.1 or later and liquid 5.14 or later.

## Usage

For RSpec helpers, use the [shopify_liquid_test_helper](https://github.com/giwa/shopify_liquid_test_helper) gem. To use the simulator on its own:

```ruby
require 'shopify_liquid_simulator'

ShopifyLiquidSimulator.register_tags

template = Liquid::Template.parse("{{ product.price | money }}")
template.render('product' => { 'price' => 1999 }) # => "$19.99"
```

`register_tags` also takes a `Liquid::Environment` if you don't want to change the default one.

Store data comes from the variables you pass, under the names Shopify uses. A rendered snippet sees them too, if they have the name of a Shopify object. For example, `money` reads `shop.money_format` and `asset_url` reads `shop.permanent_domain`. An image is a hash with `src`, `width`, `height` and `alt`.

### Snippets and assets

`render` and `include` read `snippets/<name>.liquid`, and `inline_asset_content` reads `assets/<name>`, both from the working directory. To read them from somewhere else, set a callable that returns the content, or `nil` if there is none:

```ruby
ShopifyLiquidSimulator::Render.snippet_provider = ->(name) { snippets[name] }
ShopifyLiquidSimulator::Filters::HtmlFilters.asset_provider = ->(name) { assets[name] }
```

### Registers

Pass what isn't a Liquid variable as registers: `template.render(assigns, registers: { ... })`.

| Register | Used by |
| --- | --- |
| `:translations` | `t` and named date formats. The parsed content of a locale file |
| `:locale` | The language code in a "Translation missing" message |
| `:path`, `:query` | `paginate` and `form`. The path and the parameters of the current page |
| `:root` | `form` and the customer link filters. The path of the page's language, such as `/ja` |
| `:form` | `form`. The result of a submitted form, such as `{ 'form_type' => 'contact', 'posted_successfully?' => true }` |
| `:unsupported` | A callable that receives `(kind, name)` when something is approximated or skipped, or a translation is missing |

## Run a theme on localhost

```
shopify_liquid_simulator serve path/to/theme
```

This serves the theme at `http://127.0.0.1:9292` with sample products, collections, pages and customers. It has a working cart, with subscriptions and discounts, and a login. It needs no connection to Shopify, and lists everything it couldn't simulate at `/__simulator__/report`.

- [Run a theme on localhost](docs/local-server.md): options, how to test against it, and what is and isn't simulated
- [Data format](docs/data-format.md): use your own mock data
- [Use data from a real store](docs/dump.md): download a theme and its data with Shopify CLI

The cart computes selling plans and discounts from the mock data, but it doesn't reproduce these parts of Shopify:

- Who and what a discount is for (minimum amounts, customers, dates, usage limits), and which discounts combine. All that you declare apply together.
- Shipping and "buy X get Y" discounts, and discounts on orders.
- Prepaid plans with more than one delivery per order, and the orders after the first.

## Implementation status

This table lists every tag and filter in [Shopify's Liquid reference](https://shopify.dev/docs/api/liquid) as of December 2026. Objects are not listed, because you pass them in as plain Ruby data.

- ✓: implemented
- △: implemented with the limit in the note
- Empty: not implemented. An unknown tag is a syntax error. An unknown filter returns its input, unless you render with `strict_filters: true`

"Liquid gem" marks what the liquid gem already provides. The specs for the rest compare against the outputs that Shopify publishes in the reference.

| Name | Category | Liquid gem | Simulator | Note |
| --- | --- | --- | --- | --- |
| assign | tag | ✓ | ✓ |  |
| block | tag |  |  | Works in the [local server](docs/local-server.md) only |
| break | tag | ✓ | ✓ |  |
| capture | tag | ✓ | ✓ |  |
| case | tag | ✓ | ✓ |  |
| comment | tag | ✓ | ✓ |  |
| content_for | tag |  |  | Works in the [local server](docs/local-server.md) only |
| continue | tag | ✓ | ✓ |  |
| cycle | tag | ✓ | ✓ |  |
| decrement | tag | ✓ | ✓ |  |
| doc | tag | ✓ | ✓ |  |
| echo | tag | ✓ | ✓ |  |
| for | tag | ✓ | ✓ |  |
| form | tag |  | ✓ |  |
| if | tag | ✓ | ✓ |  |
| include | tag | ✓ | ✓ |  |
| increment | tag | ✓ | ✓ |  |
| javascript | tag |  | △ | Prints nothing in place, as on Shopify. Bundling is up to the host |
| layout | tag |  | △ | Recorded in `registers[:layout]`; the host applies it |
| liquid | tag | ✓ | ✓ |  |
| paginate | tag |  | ✓ |  |
| partial | tag |  | △ | Renders its body. Refreshing it from JavaScript is not simulated |
| raw | tag | ✓ | ✓ |  |
| render | tag | ✓ | ✓ | App blocks (`{% render block %}`) are reported and left out |
| section | tag |  |  | Works in the [local server](docs/local-server.md) only |
| sections | tag |  |  | Works in the [local server](docs/local-server.md) only |
| style | tag |  | ✓ |  |
| stylesheet | tag |  | △ | Same as `javascript` |
| tablerow | tag | ✓ | ✓ |  |
| unless | tag | ✓ | ✓ |  |
| schema | tag |  | △ | Prints nothing, as on Shopify. Reading it is up to the host |
| abs | filter | ✓ | ✓ |  |
| append | filter | ✓ | ✓ |  |
| applicable_disclosures | filter |  | ✓ | Returns every disclosure, as Shopify does for an unknown jurisdiction |
| article_img_url | filter |  | ✓ |  |
| asset_img_url | filter |  | ✓ |  |
| asset_url | filter |  | ✓ |  |
| at_least | filter | ✓ | ✓ |  |
| at_most | filter | ✓ | ✓ |  |
| avatar | filter |  | △ | An HTML comment |
| base64_decode | filter | ✓ | ✓ |  |
| base64_encode | filter | ✓ | ✓ |  |
| base64_url_safe_decode | filter | ✓ | ✓ |  |
| base64_url_safe_encode | filter | ✓ | ✓ |  |
| blake3 | filter |  |  |  |
| brightness_difference | filter |  | ✓ |  |
| camelize | filter |  | ✓ |  |
| capitalize | filter | ✓ | ✓ |  |
| ceil | filter | ✓ | ✓ |  |
| collection_img_url | filter |  | ✓ |  |
| color_brightness | filter |  | ✓ |  |
| color_contrast | filter |  | ✓ |  |
| color_darken | filter |  | ✓ |  |
| color_desaturate | filter |  | ✓ |  |
| color_difference | filter |  | ✓ |  |
| color_extract | filter |  | ✓ |  |
| color_lighten | filter |  | ✓ |  |
| color_mix | filter |  | ✓ |  |
| color_modify | filter |  | ✓ |  |
| color_saturate | filter |  | ✓ |  |
| color_to_hex | filter |  | ✓ |  |
| color_to_hsl | filter |  | ✓ |  |
| color_to_oklch | filter |  | ✓ |  |
| color_to_rgb | filter |  | ✓ |  |
| compact | filter | ✓ | ✓ |  |
| concat | filter | ✓ | ✓ |  |
| currency_selector | filter |  |  | Deprecated by Shopify |
| customer_login_link | filter |  | ✓ |  |
| customer_logout_link | filter |  | ✓ |  |
| customer_register_link | filter |  | ✓ |  |
| date | filter | ✓ | △ | Named formats are the English ones; add others under `date_formats` in the locale file |
| default | filter | ✓ | ✓ |  |
| default_errors | filter |  | △ | The reference shows no output to compare with |
| default_pagination | filter |  | ✓ |  |
| divided_by | filter | ✓ | ✓ |  |
| downcase | filter | ✓ | ✓ |  |
| escape | filter | ✓ | ✓ |  |
| escape_once | filter | ✓ | ✓ |  |
| external_video_tag | filter |  | ✓ |  |
| external_video_url | filter |  | ✓ |  |
| file_img_url | filter |  | ✓ |  |
| file_url | filter |  | ✓ |  |
| find | filter | ✓ | ✓ |  |
| find_index | filter | ✓ | ✓ |  |
| first | filter | ✓ | ✓ |  |
| floor | filter | ✓ | ✓ |  |
| font_face | filter |  | △ | URLs point at files the simulator does not have |
| font_modify | filter |  | △ | Every variant is assumed to exist |
| font_url | filter |  | △ | Same as `font_face` |
| format_address | filter |  | ✓ |  |
| global_asset_url | filter |  | ✓ |  |
| handleize | filter |  | △ | ASCII as documented. Letters of other scripts are kept; the reference does not cover them |
| has | filter | ✓ | ✓ |  |
| hex_to_rgba | filter |  | ✓ |  |
| highlight | filter |  | ✓ |  |
| highlight_active_tag | filter |  | ✓ |  |
| hmac_sha1 | filter |  | ✓ |  |
| hmac_sha256 | filter |  | ✓ |  |
| image_tag | filter |  | △ | `loading` is not set to `lazy` for you further down the page |
| image_url | filter |  | ✓ | Without a size it returns the plain URL, which Dawn relies on. The reference calls that an error |
| img_tag | filter |  | ✓ |  |
| img_url | filter |  | ✓ |  |
| inline_asset_content | filter |  | ✓ |  |
| item_count_for_variant | filter |  | ✓ |  |
| join | filter | ✓ | ✓ |  |
| json | filter |  | △ | Prints the data you pass. Shopify picks its own fields for a product |
| last | filter | ✓ | ✓ |  |
| line_items_for | filter |  | ✓ |  |
| link_to | filter |  | ✓ |  |
| link_to_add_tag | filter |  | ✓ |  |
| link_to_remove_tag | filter |  | ✓ |  |
| link_to_tag | filter |  | ✓ |  |
| link_to_type | filter |  | ✓ |  |
| link_to_vendor | filter |  | ✓ |  |
| login_button | filter |  | △ | An HTML comment |
| lstrip | filter | ✓ | ✓ |  |
| map | filter | ✓ | ✓ |  |
| md5 | filter |  | ✓ |  |
| media_tag | filter |  | ✓ |  |
| metafield_tag | filter |  | ✓ | List types other than text and metaobject lists are not covered, as on Shopify |
| metafield_text | filter |  | ✓ | Same as `metafield_tag` |
| minus | filter | ✓ | ✓ |  |
| model_viewer_tag | filter |  | △ | The element only; Google's script is not loaded |
| modulo | filter | ✓ | ✓ |  |
| money | filter |  | ✓ |  |
| money_amount | filter |  | ✓ |  |
| money_with_currency | filter |  | ✓ |  |
| money_without_currency | filter |  | ✓ |  |
| money_without_trailing_zeros | filter |  | ✓ |  |
| newline_to_br | filter | ✓ | ✓ |  |
| payment_button | filter |  | △ | A disabled button in the documented container |
| payment_terms | filter |  | △ | An HTML comment |
| payment_type_img_url | filter |  | △ | URL without Shopify's fingerprint |
| payment_type_svg_tag | filter |  | △ | A frame with the card name, not the logo |
| placeholder_svg_tag | filter |  | △ | A plain box, not Shopify's artwork |
| pluralize | filter |  | ✓ |  |
| plus | filter | ✓ | ✓ |  |
| preload_tag | filter |  | ✓ |  |
| prepend | filter | ✓ | ✓ |  |
| product_img_url | filter |  | ✓ |  |
| reject | filter | ✓ | ✓ |  |
| remove | filter | ✓ | ✓ |  |
| remove_first | filter | ✓ | ✓ |  |
| remove_last | filter | ✓ | ✓ |  |
| replace | filter | ✓ | ✓ |  |
| replace_first | filter | ✓ | ✓ |  |
| replace_last | filter | ✓ | ✓ |  |
| reverse | filter | ✓ | ✓ |  |
| round | filter | ✓ | ✓ |  |
| rstrip | filter | ✓ | ✓ |  |
| script_tag | filter |  | ✓ |  |
| sha1 | filter |  | ✓ |  |
| sha256 | filter |  | ✓ |  |
| shopify_asset_url | filter |  | △ | URL without Shopify's fingerprint |
| size | filter | ✓ | ✓ |  |
| slice | filter | ✓ | ✓ |  |
| sort | filter | ✓ | ✓ |  |
| sort_by | filter |  | ✓ |  |
| sort_natural | filter | ✓ | ✓ |  |
| split | filter | ✓ | ✓ |  |
| standard_event_data | filter |  | △ | Selected variant and cart payloads are simplified |
| strip | filter | ✓ | ✓ |  |
| strip_html | filter | ✓ | ✓ |  |
| strip_newlines | filter | ✓ | ✓ |  |
| structured_data | filter |  | △ | Matches for a product with one variant. `ProductGroup` and `Article` are simplified |
| stylesheet_tag | filter |  | ✓ |  |
| sum | filter | ✓ | ✓ |  |
| time_tag | filter |  | △ | Same as `date` |
| times | filter | ✓ | ✓ |  |
| translate | filter |  | △ | `zero`, `one` and `other` plurals only |
| truncate | filter | ✓ | ✓ |  |
| truncatewords | filter | ✓ | ✓ |  |
| uniq | filter | ✓ | ✓ |  |
| unit_price_with_measurement | filter |  | ✓ |  |
| upcase | filter | ✓ | ✓ |  |
| url_decode | filter | ✓ | ✓ |  |
| url_encode | filter | ✓ | ✓ |  |
| url_escape | filter |  | ✓ |  |
| url_for_type | filter |  | ✓ |  |
| url_for_vendor | filter |  | ✓ |  |
| url_param_escape | filter |  | ✓ |  |
| video_tag | filter |  | △ | Same as `image_tag` |
| weight_with_unit | filter |  | ✓ |  |
| where | filter | ✓ | ✓ |  |
| within | filter |  | ✓ |  |

## Development

```
bundle install
bundle exec rspec
bundle exec rubocop
```

`bundle exec rspec spec/e2e` runs only the browser tests. They need Google Chrome or Chromium. To run the rest without a browser, use `bundle exec rspec --exclude-pattern 'spec/e2e/**/*_spec.rb'`.

## Contributing

1. Fork the repository.
2. Create a branch.
3. Add a spec with an expected value from Shopify's documentation, and update the table above.
4. Open a pull request.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Disclaimer

This project is not affiliated with or endorsed by Shopify.

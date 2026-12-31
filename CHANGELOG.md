# Changelog

## 0.1.3 (unreleased)

### Changed

- Requires Ruby 3.1 and liquid 5.14. ActiveSupport is no longer a dependency.
- `render` is now the liquid gem's own tag, reading snippets from `Render.snippet_provider` as before. These things differ:
  - A parameter that is `false` or `nil` stays so. It used to become the text of the expression.
  - Without `as`, the object given by `with` or `for` is named after the snippet, as on Shopify. It used to be `object` or `item`.
  - Shopify's objects, such as `shop`, `settings`, `cart` and `product`, are visible in a snippet when you pass them to `Template#render`. Variables made with `assign` or `capture` are not.
  - `{% render block %}` parses. The app block is left out, with an HTML comment and a call to the `:unsupported` register.
  - A missing snippet renders "Could not find asset snippets/<name>.liquid".
- `url_escape` leaves `/`, `&` and other characters that are valid in a URL alone, and `url_param_escape` escapes the same characters plus `&`, as Shopify documents.
- `json` escapes `/`, `&`, `<` and `>`, as Shopify does.
- `camelize` treats every character that isn't a letter or digit as a word break.
- `handleize` keeps letters of every script.
- The filters that change a color return a color, so that `.red`, `.rgb` and so on work on the result.

### Added

- Tags: `form`, `paginate`, `style`, `layout`, `partial`, `schema`, `javascript`, `stylesheet`, and `include` with the snippet provider.
- Filters: `handle`, money, color, URL, image and media, font, HTML, translation, metafield, cart and tag filters. See the table in the README.
- `shopify_liquid_simulator serve` runs a theme directory on localhost with mock data, a cart and a customer login. See [docs/local-server.md](docs/local-server.md).
- The local server's cart keeps selling plans, and computes automatic discounts and discount codes from the mock data. See [docs/data-format.md](docs/data-format.md#selling-plans).
- `shopify_liquid_simulator dump` saves a store's products, menus and other public content as mock data, through Shopify CLI. See [docs/dump.md](docs/dump.md).

# Run a theme on localhost

The local server renders a theme directory with mock data, so that a person or an agent can use the shop in a browser without a connection to Shopify.

```
shopify_liquid_simulator serve path/to/theme
```

It listens on `http://127.0.0.1:9292`, which only your own machine can reach. Stop it with Ctrl+C. Changes to theme files show on the next page load. Changes to data show after a reset or a restart.

| Option | Meaning |
| --- | --- |
| `--data DIR` | Your own mock data. See [Data format](data-format.md) |
| `--port PORT` | The port, or `0` for a free one |
| `--host HOST` | The address to listen on. Anyone who can reach the address can use the server |
| `--allow-external` | Let pages load files from other hosts |

## Test against it

The sample customer is `taylor@example.com` with the password `password`. These routes control the state:

| Route | Effect |
| --- | --- |
| `POST /__simulator__/reset` | Forgets all carts, logins and reports, and reads the data again |
| `GET /__simulator__/login?email=taylor@example.com` | Logs the browser in and opens the account page. Without `email`, it uses the first customer |
| `GET /account/logout` | Logs the browser out |
| `GET /__simulator__/report` | What was not simulated, as JSON |

Each browser session has its own cart and login, so a test with a fresh session starts empty even without a reset.

In Ruby, you can start the server from a test:

```ruby
require 'shopify_liquid_simulator/server'

server = ShopifyLiquidSimulator::Server.new(theme: 'path/to/theme', port: 0).start
server.url # => "http://127.0.0.1:50123"
server.stop
```

[spec/e2e/storefront_spec.rb](../spec/e2e/storefront_spec.rb) is a complete example with a real browser.

## See what is missing

Nothing is left out silently. Everything below is printed once in the terminal and listed in `/__simulator__/report`, with the pages where it happened:

| `kind` | What happened |
| --- | --- |
| `error` | A Liquid error, such as an unknown tag, with the file and line. It is also visible on the page |
| `filter` | An unknown filter, or one that is only approximated |
| `object` | A property that Shopify documents but the data lacks, or an object that only Shopify has |
| `app block` | An app block. A comment in the HTML marks the place |
| `external request` | A script, font or image from another host that the browser blocked |
| `data` | A setting that points to a product, collection or page that the data lacks |
| `translation`, `template`, `asset`, `image`, `font`, `Shopify file` | A missing text or file |
| `route` | A URL that doesn't exist, or that the server doesn't simulate |
| `filter parameter` | A collection filter that is not simulated |

The browser is told not to contact any other host, with a `Content-Security-Policy` header. Third-party scripts therefore don't run, and each one is in the report. A script that depends on them can fail in the browser console.

## What is simulated

- Layouts, JSON and Liquid templates, alternate templates with `?view=`, sections, section groups, theme blocks, static blocks, snippets, assets, bundled `{% javascript %}` and `{% stylesheet %}`, theme settings, and languages under their own path.
- Pages: home, product, collection (also by tag, vendor and type), collection list, cart, page, blog, article, search, policies, gift card, password, 404, and the classic account pages.
- Ajax: `/cart.js`, `/cart/add.js`, `/cart/change.js`, `/cart/update.js`, `/cart/clear.js` with bundled sections, `/products/<handle>.js`, `/search/suggest`, `/recommendations/products`, and section rendering with `?sections=` and `?section_id=`.
- Selling plans: on the product, with `?selling_plan=`, and on cart lines through `/cart/add`, `/cart/add.js` and `/cart/change.js`.
- Discounts on the cart: automatic ones, and codes sent as `discount` to `/cart/update.js`. They come from [`discounts.json`](data-format.md#discounts).
- Sorting, and filters for availability, price and product options.
- Forms: login, registration, addresses, contact, newsletter, comments and language.

## What is not

- Checkout, payment buttons, shipping rates, taxes and B2B.
- The rules of discounts: minimum amounts, customers, dates, usage limits, one-time purchases only, and which discounts combine. Every automatic discount and every known code applies to all purchases, one after the other. Shipping and "buy X get Y" discounts, `/discount/<code>` links and discounts on orders are missing too.
- Prepaid selling plans, whose price covers more than one delivery, and what happens after the first order of a plan.
- Apps: app blocks, app embeds and app proxies.
- New customer accounts, which Shopify hosts. For a theme without `templates/customers`, the account pages say that the template is missing. The login still works through `/__simulator__/login`.
- Shopify's fonts, analytics, consent banner and Shop Pay.
- Shopify's search relevance and recommendations. Search finds what contains all the words, and recommendations are products of the same collections.
- Resized images. An image is served in its own size.
- The theme editor, metaobject pages, `robots.txt` and `sitemap.xml`.

# Data format

The local server reads its store data from a directory of JSON files. The [sample data](../sample_data) that comes with the gem uses this format, and `shopify_liquid_simulator dump` writes it.

Pass your own directory with `--data`. A file that your directory lacks is taken from the sample data, and the server lists those files when it starts. To have, for example, no pages at all, write a `pages.json` that contains `[]`.

## Rules for all files

- Keys have the names of the properties in [Shopify's Liquid reference](https://shopify.dev/docs/api/liquid/objects). You can add any property from there, and themes will see it.
- Prices are whole numbers in cents: `1999` is $19.99. That is so for every currency, as in Liquid: `100000` is ¥1,000.
- `handle` is required in products, collections, pages, blogs and menus. An `id` that you leave out is made from the handle, and stays the same between runs.
- An image is `{ "src": "files/mug.jpg", "alt": "A mug", "width": 1200, "height": 1200 }`. The file belongs in `files/` in the data directory. For a missing file, the server draws a gray box with the name, and reports it.
- Properties that follow from others, such as `url`, `price_min` or `orders_count`, are computed.

## Files

| File | Content |
| --- | --- |
| `shop.json` | The `shop` object: `name`, `currency`, `money_format`, `money_with_currency_format`, `address`, and `policies` as a list of `handle`, `title` and `body` |
| `products.json` | List of products |
| `collections.json` | List of collections. `products` is a list of product handles, in order. Without it, the collection has all products |
| `pages.json` | List of pages with `title` and `content` |
| `blogs.json` | List of blogs. `articles` is a list from newest to oldest, and an article can have `comments` |
| `menus.json` | List of menus. A link has `title`, `url` and, for a submenu, `links` |
| `customers.json` | List of customers with `email`, `password`, `addresses` and `orders` |
| `gift_cards.json` | List of gift cards with `id`, `code`, `balance` and `initial_value` |
| `discounts.json` | List of [discounts](#discounts) on the cart |
| `localization.json` | `available_languages` and `available_countries`. A language with the `root_url` `/ja` is served under `/ja` |
| `images.json` | `alt`, `width` and `height` by file name, for images chosen in theme settings |
| `metaobjects.json` | Fields by type and handle: `{ "author": { "ed": { "name": { "type": "single_line_text_field", "value": "Ed" } } } }` |

### Products

This is enough for a product:

```json
[{ "handle": "mug", "title": "Mug", "price": 1800 }]
```

With variants:

```json
[
  {
    "handle": "tee",
    "title": "Tee",
    "vendor": "Sample Wear",
    "type": "Shirts",
    "tags": ["cotton"],
    "description": "<p>A T-shirt.</p>",
    "options": ["Size", "Color"],
    "swatches": { "Green": { "color": "#588157" } },
    "variants": [
      {
        "id": 100201,
        "options": ["S", "Green"],
        "price": 2500,
        "compare_at_price": 3000,
        "sku": "TEE-S",
        "weight": 180,
        "image": "files/tee.jpg",
        "inventory_management": "shopify",
        "inventory_policy": "deny",
        "inventory_quantity": 3
      }
    ],
    "images": [{ "src": "files/tee.jpg", "alt": "Green T-shirt", "width": 1200, "height": 1200 }],
    "metafields": {
      "custom": { "care": { "type": "single_line_text_field", "value": "Wash cold" } }
    }
  }
]
```

- A variant's `image` is the `src` of one of the product's images.
- `weight` is in grams.
- `available` follows from the stock unless you set it. The cart refuses more than the stock when `inventory_management` is `shopify` and `inventory_policy` is `deny`.

### Selling plans

A product with subscriptions or pre-orders has `selling_plan_groups`:

```json
[
  {
    "handle": "coffee",
    "title": "Coffee",
    "price": 2000,
    "requires_selling_plan": false,
    "selling_plan_groups": [
      {
        "name": "Subscribe and save",
        "selling_plans": [
          {
            "id": 9001,
            "name": "Every month, 10% off",
            "options": [{ "name": "Delivery every", "value": "Month" }],
            "price_adjustments": [{ "value_type": "percentage", "value": 10 }]
          }
        ]
      }
    ]
  }
]
```

- The `value_type` of a price adjustment is `percentage`, `fixed_amount` (cents off) or `price` (the new price in cents). The first adjustment sets the price in the cart.
- `description`, `recurring_deliveries` (`true` unless you set it) and `checkout_charge` are optional. A pre-order that takes 20% now has `"checkout_charge": { "value_type": "percentage", "value": 20 }`.
- Every variant is sold with every plan of its product. To limit a variant, list its plans: `"selling_plan_allocations": [{ "selling_plan_id": 9001 }]`, or `[]` for none.
- The prices of a plan and the `options` of a group are computed.

### Discounts

```json
[
  { "code": "WELCOME10", "value_type": "percentage", "value": 10 },
  { "title": "Mug sale", "value_type": "fixed_amount", "value": 200, "products": ["mug"] }
]
```

- With a `code`, a discount applies once the theme sends the code to `/cart/update.js`. With only a `title`, it applies to every cart.
- With `products`, a list of handles, it is a discount on those lines. Without, it is a discount on the whole cart.
- A `fixed_amount` is in cents. It is taken off once and split over the lines in proportion to their prices.

The sample data has the codes `WELCOME10` and `MUG2`, and no automatic discounts. To have no discounts at all, write a `discounts.json` that contains `[]`.

### Metafields

A metafield is `{ "type": ..., "value": ... }`, under its namespace and key. A reference holds the handle of what it points to:

| Type | Value |
| --- | --- |
| `product_reference`, `collection_reference`, `page_reference` | `"mug"` |
| `article_reference` | `"news/first-post"` |
| `metaobject_reference` | `"author/ed"` |
| `variant_reference` | The variant's id |
| `file_reference` | An image, or a file name such as `"files/mug.jpg"` |
| `list.` and any of these | A list of such values |

### Orders

An order belongs to a customer. A line needs a `variant_id` and a `quantity`. Give it a `title` and a `price` as well if the product no longer exists.

```json
[
  {
    "email": "taylor@example.com",
    "password": "password",
    "first_name": "Taylor",
    "last_name": "Example",
    "addresses": [{ "id": 1, "default": true, "address1": "1 Sample Street", "city": "Springfield", "country": "United States" }],
    "orders": [{ "id": 6001, "name": "#1001", "created_at": "2025-01-20T12:00:00Z", "line_items": [{ "variant_id": 100201, "quantity": 1 }] }]
  }
]
```

Use made-up customers only. `dump` never saves real ones.

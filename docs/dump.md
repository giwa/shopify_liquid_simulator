# Use data from a real store

You can copy a theme and the public content of a store with [Shopify CLI](https://shopify.dev/docs/api/shopify-cli), and then work offline. All steps only read from the store.

1. Download the theme:

   ```
   shopify theme pull --store example.myshopify.com --live --path theme
   ```

2. Sign in for the store commands. This needs permission to read the store's products, content, menus and files:

   ```
   shopify store auth --store example.myshopify.com --scopes read_products,read_inventory,read_content,read_online_store_navigation,read_files,read_metaobjects,read_locales,read_legal_policies
   ```

3. Save the data. Leave out `--images` to get placeholders instead of downloading the images:

   ```
   shopify_liquid_simulator dump --store example.myshopify.com --out data --images
   ```

4. Serve both:

   ```
   shopify_liquid_simulator serve theme --data data
   ```

The dump overwrites files of the same name in the output directory. It can hold unpublished prices or texts, so treat it as private and don't commit it to a public repository.

## What Shopify CLI can and can't do

- `shopify theme pull` downloads theme files only. No theme command exports products, collections, pages or menus.
- `shopify store execute` runs Admin API queries, which is what `dump` uses. It refuses to change anything unless it is given `--allow-mutations`, and `dump` never passes that option.
- Neither can export what apps add to the storefront, or the search and filter settings.

## What is saved

Shop name, email, currency, country and policies, published languages, active products with variants, images and metafields, collections, pages, blogs, articles, menus, images from Files, and metaobjects.

These are never requested: customers, orders and blog comments. The sample customers and orders are used instead. Discounts aren't saved either, so the sample discount codes work until you write a [`discounts.json`](data-format.md#discounts).

These are not saved: videos and 3D models, more than 20 media or 30 metafields per product, more than 10 metafields per variant, translations of products and pages, countries other than the shop's own, market prices, and selling plans. The command prints a warning for each product that has more media or metafields than were saved.

## How far this is tested

The queries are checked against the public schema of the Admin API, versions 2026-07 and 2026-10. The conversion is tested with made-up answers and a stand-in for the `shopify` command. It has not been run against a live store.

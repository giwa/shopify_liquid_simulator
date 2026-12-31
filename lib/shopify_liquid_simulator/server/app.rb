# frozen_string_literal: true

require 'uri'

module ShopifyLiquidSimulator
  class Server
    # Answers requests: the storefront's routes, its Ajax API and the simulator's own controls.
    class App
      # Pages, tried in order. The captures are the arguments of the method.
      PAGES = {
        %r{\A/\z} => :home,
        %r{\A/collections/?\z} => :collections,
        %r{\A/collections/(vendors|types)\z} => :collection_by,
        %r{\A/collections/[^/]+/products/([^/]+)\z} => :product_in_collection,
        %r{\A/collections/([^/]+)(?:/([^/]+))?\z} => :collection,
        %r{\A/products/([^/]+)\z} => :product,
        %r{\A/pages/([^/]+)\z} => :page,
        %r{\A/blogs/([^/]+)(?:/tagged/([^/]+))?\z} => :blog,
        %r{\A/blogs/([^/]+/[^/]+)\z} => :article,
        %r{\A/policies/([^/]+)\z} => :policy,
        %r{\A/cart\z} => :cart,
        %r{\A/search(/suggest)?\z} => :search,
        %r{\A/recommendations/products\z} => :recommendations,
        %r{\A/password\z} => :password,
        %r{\A/gift_cards/[^/]+/([^/]+)\z} => :gift_card,
        %r{\A/account/(login|register|reset|activate)(?:/.*)?\z} => :account_form,
        %r{\A/account(?:/(addresses|orders/[^/]+))?\z} => :account
      }.freeze

      # Requests that are not pages. The key is the route without .js or .json.
      ACTIONS = {
        'GET /cart' => :show_cart, 'POST /cart' => :submit_cart, 'GET /cart/add' => :add_to_cart, 'POST /cart/add' => :add_to_cart,
        'GET /cart/change' => :change_cart, 'POST /cart/change' => :change_cart, 'POST /cart/update' => :update_cart,
        'GET /cart/update' => :update_cart, 'POST /cart/clear' => :clear_cart, 'GET /cart/clear' => :clear_cart,
        'GET /search/suggest' => :suggest, 'GET /recommendations/products' => :recommend,
        'POST /account/login' => :log_in, 'GET /account/logout' => :log_out, 'POST /account' => :register,
        'POST /account/recover' => :recover, 'POST /contact' => :contact, 'POST /localization' => :localize
      }.freeze

      CONTENT_TYPES = {
        'css' => 'text/css', 'js' => 'text/javascript', 'json' => 'application/json', 'svg' => 'image/svg+xml', 'png' => 'image/png',
        'jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'gif' => 'image/gif', 'webp' => 'image/webp', 'avif' => 'image/avif',
        'ico' => 'image/x-icon', 'woff' => 'font/woff', 'woff2' => 'font/woff2', 'ttf' => 'font/ttf', 'mp4' => 'video/mp4',
        'webm' => 'video/webm', 'txt' => 'text/plain', 'html' => 'text/html'
      }.freeze

      COOKIE = '_simulator_session'

      def initialize(theme:, data: nil, log: nil, allow_external: false)
        @report = Report.new(log)
        @environment = build_environment
        @theme = Theme.new(theme, @environment)
        @directory = data
        @allow_external = allow_external
        @mutex = Mutex.new
        reset
      end

      attr_reader :report, :data

      # Back to the state at the start: data read again, no sessions, empty report.
      def reset
        @data = StoreData.new(@directory)
        @sessions = {}
        @accounts = @data['customers'].dup
        @report.clear
      end

      # shortcut: one request at a time, because carts and caches are shared; use a lock per session if pages get slow
      def call(verb:, path:, host:, query: [], params: {}, headers: {}, cookies: {})
        @mutex.synchronize do
          session = @sessions[cookies[COOKIE]] || Session.new.tap { |fresh| @sessions[fresh.id] = fresh }
          locale, root = locale_of(path)
          request = Request.new(verb: verb, path: path, host: host, session: session, locale: locale, root: root,
                                query: Request.flat(query), params: params, headers: headers)
          response = answer(request)
          response.headers['Set-Cookie'] ||= "#{COOKIE}=#{session.id}; Path=/; HttpOnly; SameSite=Lax"
          response.headers['Content-Security-Policy'] = security_policy unless @allow_external
          response.headers['Cache-Control'] = 'no-store'
          response
        end
      end

      private

      # Keeps the browser from contacting any other host, and tells the simulator what a page tried to load.
      def security_policy
        "default-src 'self' data: blob: 'unsafe-inline' 'unsafe-eval'; report-uri /__simulator__/blocked"
      end

      def build_environment
        report_filter = lambda do |context, name|
          ShopifyLiquidSimulator.unsupported(context, 'filter', name)
        end
        Liquid::Environment.build do |environment|
          ShopifyLiquidSimulator.register_tags(environment)
          ThemeTags::ALL.each { |name, tag| environment.register_tag(name, tag) }
          environment.strainer_template.define_method(:invoke) do |name, *arguments|
            report_filter.call(@context, name.to_s) unless self.class.invokable?(name)
            super(name, *arguments)
          end
        end
      end

      def locale_of(path)
        languages = @data['localization']['available_languages']
        language = languages.find { |candidate| (root = candidate['root_url'].to_s.chomp('/')) != '' && "#{path}/".start_with?("#{root}/") }
        return [language['iso_code'], language['root_url'].chomp('/')] if language

        [(languages.find { |candidate| candidate['primary'] } || languages.first)['iso_code'], '']
      end

      def answer(request)
        route = request.route
        case route
        when %r{\A/__simulator__/(\w+)\z} then control(request, ::Regexp.last_match(1))
        when %r{\A/cdn/(.+)\z} then cdn(request, ::Regexp.last_match(1))
        when '/favicon.ico' then Response.text('', status: 204)
        else
          catalog = Catalog.new(@data, request, @report)
          act(request, catalog, route) || show(request, catalog)
        end
      rescue Cart::Error => e
        request.json? ? Response.json(e.body, status: e.code) : Response.redirect(Catalog.new(@data, request, @report).url('/cart'))
      end

      def act(request, catalog, route)
        name = route.sub(/\.(js|json)\z/, '')
        action = ACTIONS["#{request.verb} #{name}"]
        return send(action, request, catalog) if action && (request.verb == 'POST' || name.match?(%r{/cart/|/logout}) || request.json?)

        case [request.verb, route]
        in ['GET', %r{\A/products/([^/]+)\.js(?:on)?\z}]
          catalog.product(route[%r{([^/]+)\.js(?:on)?\z}, 1])&.then { |product| Response.json(product.ajax_json) }
        in ['POST', %r{\A/blogs/[^/]+/[^/]+/comments\z}] then comment(request)
        in ['POST', %r{\A/account/addresses(?:/([^/]+))?\z}] then save_address(request, catalog, route[%r{/addresses/([^/]+)}, 1])
        in ['POST', %r{\A/account/(?:reset|activate)}] then Response.redirect(catalog.url('/account/login'))
        else nil
        end
      end

      # --- Pages

      def show(request, catalog)
        page = page_at(request, catalog)
        return page if page.is_a?(Response)

        return sections(request, page) if request.query.key?('sections') || request.query.key?('sections[]')

        if (id = request.query['section_id'])
          html = page.section_html(id)
          return html ? Response.html(html) : Response.html('', status: 404)
        end
        Response.html(page.exist? ? page.html : missing_template(request, page), status: page.status)
      end

      def page_at(request, catalog)
        PAGES.each do |pattern, name|
          match = pattern.match(request.route) or next
          page = send(name, request, catalog, *match.captures.map { |text| text && URI.decode_www_form_component(text.gsub('+', '%2B')) })
          return page if page
        end
        @report.add('route', "#{request.verb} #{request.route}", request.path)
        render(catalog, '404', title: '404 Not Found', status: 404)
      end

      def render(catalog, template, suffix: nil, **options)
        suffix = catalog.request.query['view'] || suffix
        suffix = nil unless suffix.to_s.match?(/\A[\w-]+(\.[\w-]+)*\z/)
        PageRenderer.new(@theme, @environment, catalog, template, suffix: suffix, **options)
      end

      def missing_template(request, page)
        @report.add('template', page.template.to_s, request.path)
        page.html_around("<h1>#{HTML.escape(page.template.to_s)}</h1><p>This theme has no template for this page.</p>")
      end

      def home(_request, catalog) = render(catalog, 'index')
      def collections(_request, catalog) = render(catalog, 'list-collections', title: 'Collections')
      def password(_request, catalog) = render(catalog, 'password')

      def collection(request, catalog, handle, tags)
        data = catalog.collection(handle) or return
        request.tags = tags.split('+') if tags
        show_collection(catalog, data)
      end

      def collection_by(request, catalog, kind)
        value = request.query['q'].to_s
        key = kind == 'vendors' ? 'vendor' : 'type'
        handles = @data['products'].select { |product| product[key].to_s.casecmp?(value) }.map { |product| product['handle'] }
        show_collection(catalog, Collection.new({ 'id' => 0, 'handle' => kind, 'title' => value, 'products' => handles, "current_#{key}" => value,
                                                  'url' => catalog.url("/collections/#{kind}?#{URI.encode_www_form('q' => value)}") }, catalog))
      end

      def show_collection(catalog, collection)
        request = catalog.request
        facets = Facets.new(catalog, request.query, request.path, tags: request.tags || [])
        collection = collection.narrowed(facets)
        render(catalog, 'collection', title: collection['title'], objects: { 'collection' => collection }, suffix: collection['template_suffix'])
      end

      def product(_request, catalog, handle, collection = nil)
        product = catalog.product(handle) or return
        objects = { 'product' => product, 'collection' => collection }.compact
        render(catalog, 'product', title: product.title, objects: objects, suffix: product['template_suffix'])
      end

      def product_in_collection(request, catalog, handle)
        product(request, catalog, handle, catalog.collection(request.route.split('/')[2]))
      end

      def page(_request, catalog, handle)
        page = catalog.page(handle) or return
        render(catalog, 'page', title: page['title'], objects: { 'page' => page }, suffix: page['template_suffix'])
      end

      def blog(request, catalog, handle, tags)
        request.tags = tags.split('+') if tags
        blog = catalog.blog(handle, tags: request.tags || []) or return
        render(catalog, 'blog', title: blog['title'], objects: { 'blog' => blog }, suffix: blog['template_suffix'])
      end

      def article(_request, catalog, handle)
        article = catalog.article(handle) or return
        objects = { 'article' => article, 'blog' => catalog.blog(handle.split('/').first) }
        render(catalog, 'article', title: article['title'], objects: objects, suffix: article['template_suffix'])
      end

      # Shopify renders policies itself, inside the theme's layout.
      def policy(_request, catalog, handle)
        policy = catalog.policy(handle) or return
        page = render(catalog, 'policy', title: policy['title'], objects: { 'policy' => policy })
        Response.html(page.html_around(<<~HTML))
          <div class="shopify-policy__container"><div class="shopify-policy__title"><h1>#{HTML.escape(policy['title'])}</h1></div>
          <div class="shopify-policy__body"><div class="rte">#{policy['body']}</div></div></div>
        HTML
      end

      def cart(_request, catalog) = render(catalog, 'cart', title: 'Your Shopping Cart')

      def search(request, catalog, suggest)
        search = Search.new(catalog, request.query)
        extra = suggest ? { 'predictive_search' => search.predictive } : { 'search' => search.results }
        render(catalog, 'search', title: 'Search', extra: extra)
      end

      def recommendations(request, catalog)
        products = related(catalog, request.query)
        product = catalog.product_by_id(request.query['product_id'])
        drop = { 'performed?' => true, 'performed' => true, 'products' => products, 'products_count' => products.size,
                 'intent' => request.query['intent'] || 'related' }
        render(catalog, 'product', objects: { 'product' => product }.compact, extra: { 'recommendations' => drop })
      end

      # shortcut: products that share a collection stand in for Shopify's recommendations, and any others follow
      def related(catalog, query)
        product = catalog.product_by_id(query['product_id']) or return []
        others = product.collections.flat_map(&:products) + catalog.products
        others.uniq.reject { |other| other == product }.first((query['limit'] || 10).to_i.clamp(1, 10))
      end

      def gift_card(_request, catalog, id)
        data = @data['gift_cards'].find { |card| card['id'].to_s == id } or return
        customer = @data['customers'].first
        card = Resource.new('gift_card', { 'enabled' => true, 'expired' => false, 'expires_on' => nil, 'template_suffix' => nil, 'properties' => {},
                                           'message' => nil, 'send_on' => nil, 'recipient' => nil, 'pass_url' => nil, 'product' => nil,
                                           'variant' => nil, 'currency' => catalog.shop['currency'], 'qr_identifier' => data['code'],
                                           'last_four_characters' => data['code'].to_s[-4..], 'url' => catalog.path,
                                           'customer' => customer && Customer.new(customer, catalog) }.merge(data), catalog)
        render(catalog, 'gift_card', extra: { 'gift_card' => card })
      end

      def account_form(_request, catalog, name)
        template = { 'reset' => 'reset_password', 'activate' => 'activate_account' }.fetch(name, name)
        extra = %w[reset activate].include?(name) ? { 'customer' => Customer.new(@data['customers'].first || {}, catalog) } : {}
        render(catalog, "customers/#{template}", title: 'Account', extra: extra)
      end

      def account(_request, catalog, place)
        customer = catalog.customer or return Response.redirect(catalog.url('/account/login'))
        return render(catalog, "customers/#{place || 'account'}", title: 'Account') unless place&.start_with?('orders/')

        order = customer.orders.find { |candidate| candidate.token == place.delete_prefix('orders/') } or return
        render(catalog, 'customers/order', title: "Order #{order['name']}", extra: { 'order' => order })
      end

      def sections(request, page)
        names = [*request.query['sections'], *request.query['sections[]']].flat_map { |text| text.split(',') }
        Response.json(names.first(5).to_h { |id| [id, page.section_html(id)] })
      end

      # --- Cart

      def show_cart(_request, catalog) = Response.json(catalog.cart)

      def submit_cart(request, catalog)
        return Response.redirect(catalog.url('/checkout')) if update(request, catalog) && request.params.key?('checkout')

        Response.redirect(catalog.url('/cart'))
      end

      def add_to_cart(request, catalog)
        params = input(request)
        items = params['items'].is_a?(Array) ? params['items'] : [params]
        lines = items.map do |item|
          quantity = (item['quantity'] || 1).to_i
          raise Cart::Error.new(422, 'Cart Error', 'Quantity must be greater than 0') unless quantity.positive?

          request.session.cart.add(catalog, item['id'], quantity, properties(item['properties']) || {}, item['selling_plan'])
        end
        return Response.redirect(return_path(params) || catalog.url('/cart')) unless request.json?

        added = lines.map { |line| JSON.parse(catalog.cart.items.find { |item| item.key == line['key'] }.to_json) }
        cart_response(request, params['items'].is_a?(Array) ? { 'items' => added } : added.first, params)
      end

      def change_cart(request, catalog)
        params = input(request)
        request.session.cart.change(catalog, id: params['id'], position: params['line']&.to_i, quantity: params['quantity']&.to_i,
                                             properties: properties(params['properties']),
                                             plan: (params['selling_plan'].to_s if params.key?('selling_plan')))
        cart_result(request, catalog, params)
      end

      def update_cart(request, catalog)
        update(request, catalog)
        cart_result(request, catalog, input(request))
      end

      def clear_cart(request, catalog)
        request.session.cart.clear
        cart_result(request, catalog, {})
      end

      def update(request, catalog)
        params = input(request)
        cart = request.session.cart
        cart.update(catalog, params['updates']) if params['updates']
        cart.note = params['note'] if params.key?('note')
        cart.attributes.merge!(params['attributes']) if params['attributes'].is_a?(Hash)
        cart.attributes.reject! { |_, value| value.to_s.empty? }
        cart.discount_codes = params['discount'].to_s.split(',').map(&:strip).reject(&:empty?).uniq(&:downcase) if params.key?('discount')
        cart
      end

      def cart_result(request, catalog, params)
        return Response.redirect(return_path(params) || catalog.url('/cart')) unless request.json?

        cart_response(request, JSON.parse(catalog.cart.to_json), params)
      end

      # `sections` in the body asks for sections of a page along with the cart.
      def cart_response(request, body, params)
        names = params['sections'].is_a?(String) ? params['sections'].split(',') : params['sections']
        return Response.json(body) if names.nil? || names.empty?

        url = params['sections_url'] || page_that_sent(request)
        unless url.start_with?('/')
          text = 'sections_url must begin with /'
          raise Cart::Error.new(400, 'Bad Request', text)
        end
        path, query = url.split('?', 2)
        place = request.at(path, Request.flat(URI.decode_www_form(query.to_s)))
        page = page_at(place, Catalog.new(@data, place, @report))
        rendered = names.first(5).to_h { |id| [id, page.is_a?(Response) ? nil : page.section_html(id)] }
        Response.json(body.merge('sections' => rendered))
      end

      def properties(value) = value.is_a?(Hash) ? value.reject { |_, text| text.to_s.empty? } : nil
      def input(request) = request.verb == 'GET' ? Request.nested(request.query.flat_map { |k, v| [v].flatten.map { |x| [k, x] } }) : request.params

      # --- Search and recommendations as JSON

      def suggest(request, catalog) = Response.json(Search.new(catalog, request.query).suggestions)

      def recommend(request, catalog)
        products = related(catalog, request.query).map(&:ajax_json)
        Response.json({ 'intent' => request.query['intent'] || 'related', 'products' => products })
      end

      # --- Customer and forms

      def log_in(request, catalog)
        email, password = (request.params['customer'] || {}).values_at('email', 'password')
        account = @accounts.find { |customer| customer['email'].to_s.casecmp?(email.to_s) && customer['password'].to_s == password.to_s }
        if account
          request.session.customer = copy(account)
          Response.redirect(return_path(request.params) || return_path('return_to' => request.params['checkout_url']) || catalog.url('/account'))
        else
          failed(request, catalog, '/account/login', 'customer_login', 'form' => 'Incorrect email or password.')
        end
      end

      def log_out(request, catalog)
        request.session.customer = nil
        Response.redirect(catalog.url('/'))
      end

      def register(request, catalog)
        fields = (request.params['customer'] || {}).slice('first_name', 'last_name', 'email', 'password', 'accepts_marketing')
        errors = {}
        errors['email'] = 'Email is invalid.' unless fields['email'].to_s.include?('@')
        errors['password'] = "Password can't be blank." if fields['password'].to_s.empty?
        errors['email'] = 'This email address is already associated with an account.' if @accounts.any? { |c| c['email'].casecmp?(fields['email'].to_s) }
        return failed(request, catalog, '/account/register', 'create_customer', errors, fields.except('password')) unless errors.empty?

        account = fields.merge('id' => StoreData.id_for(fields['email']), 'orders' => [], 'addresses' => [])
        @accounts << account
        request.session.customer = copy(account)
        Response.redirect(return_path(request.params) || catalog.url('/'))
      end

      def recover(request, catalog)
        request.session.form = { 'form_type' => 'recover_customer_password', 'posted_successfully?' => true }
        Response.redirect(catalog.url('/account/login#recover'))
      end

      # Contact and newsletter forms, which both post to /contact.
      def contact(request, _catalog)
        type = request.params['form_type'] || 'contact'
        fields = request.params[type == 'customer' ? 'customer' : 'contact'] || {}
        valid = fields['email'].to_s.include?('@')
        request.session.form = fields.transform_keys(&:to_s).merge('form_type' => type, 'posted_successfully?' => valid)
                                     .merge(valid ? {} : { 'errors' => errors('email' => 'Email is invalid.') })
        path = page_that_sent(request).split('?').first
        Response.redirect("#{path}#{"?#{type}_posted=true" if valid}#contact_form")
      end

      def comment(request)
        request.session.form = { 'form_type' => 'new_comment', 'posted_successfully?' => true }
        Response.redirect("#{request.path.delete_suffix('/comments')}?comment_posted=true#comments")
      end

      def save_address(request, catalog, id)
        customer = request.session.customer or return Response.redirect(catalog.url('/account/login'))
        list = customer['addresses'] ||= []
        saved = list.find { |address| address['id'].to_s == id }
        return if id && saved.nil?

        if request.params['_method'] == 'delete' then list.delete(saved)
        else
          fields = (request.params['address'] || {}).slice(*Address::FIELDS)
          saved ||= { 'id' => StoreData.id_for("address/#{list.size}/#{fields}") }.tap { |fresh| list << fresh }
          saved.merge!(fields)
          list.each { |address| address['default'] = address.equal?(saved) } if %w[1 on true].include?(request.params.dig('address', 'default'))
        end
        Response.redirect(catalog.url('/account/addresses'))
      end

      def localize(request, catalog)
        country = request.params['country_code']
        request.session.country = country if catalog.countries.any? { |candidate| candidate['iso_code'] == country }
        code = request.params['language_code'] || request.params['locale_code'] || request.locale
        path = return_path(request.params) || '/'
        _, root = locale_of(path)
        language = @data['localization']['available_languages'].find { |candidate| candidate['iso_code'] == code }
        path = path.delete_prefix(root)
        path = "/#{path}" unless path.start_with?('/')
        Response.redirect("#{language ? language['root_url'].to_s.chomp('/') : root}#{path}")
      end

      def failed(request, catalog, path, form, messages, fields = {})
        request.session.form = fields.merge('form_type' => form, 'posted_successfully?' => false, 'errors' => errors(messages))
        Response.redirect(catalog.url(path))
      end

      def errors(messages) = FormErrors.new(messages)
      def copy(data) = JSON.parse(JSON.generate(data))

      # Only paths of this site, so that a form can't send the browser elsewhere.
      def return_path(params)
        path = params['return_to'].to_s
        path if path.match?(%r{\A/(?![/\\])})
      end

      def page_that_sent(request)
        URI(request.referer.to_s).then { |uri| [uri.path, uri.query].compact.join('?') }.then { |path| path.start_with?('/') ? path : '/' }
      rescue URI::InvalidURIError
        '/'
      end

      # --- Files

      def cdn(request, name)
        case name
        when %r{\Ashop/t/\d+/assets/(.+)\z} then asset(request, ::Regexp.last_match(1))
        when %r{\Ashop/t/\d+/compiled_assets/([\w.-]+)\z} then file(::Regexp.last_match(1), @theme.bundle(::Regexp.last_match(1)))
        when %r{\Ashop/((?:files|products|collections|articles)/.+)\z} then image(request, ::Regexp.last_match(1))
        when %r{/payment_icons/([\w-]+)\.svg\z} then placeholder(::Regexp.last_match(1), 38, 24)
        else
          @report.add(name.start_with?('fonts/') ? 'font' : 'Shopify file', name, request.path)
          name.end_with?('.js') ? file(name, "/* #{name.tr('*', '')} is not simulated */") : file(name, nil)
        end
      end

      def asset(request, name)
        page = PageRenderer.new(@theme, @environment, Catalog.new(@data, request, @report), 'index')
        name = URI.decode_www_form_component(name)
        content = page.asset(name) || (page.asset(name.sub(/\.css\z/, '.scss')) if name.end_with?('.css'))
        @report.add('asset', name, request.path) unless content
        file(name, content)
      end

      # shortcut: images are served in their own size, whatever width a URL asks for; resize when a test measures downloads
      def image(request, name)
        name = URI.decode_www_form_component(name)
        original = name.sub(/_(?:\d+x\d*|x\d+|pico|icon|thumb|small|compact|medium|large|grande)(?:_crop_\w+)?(?=\.\w+\z)/, '')
        path = [name, original].lazy.filter_map { |candidate| @data.file(candidate.delete_prefix('files/')) }.first
        return file(path, File.binread(path)) if path

        @report.add('image', name, request.path)
        width, height = request.query.values_at('width', 'height').map { |size| size.to_i.clamp(0, 5760) }
        placeholder(File.basename(name), width.zero? ? 1200 : width, if height.zero?
                                                                       width.zero? ? 1200 : width
                                                                     else
                                                                       height
                                                                     end)
      end

      def placeholder(text, width, height)
        Response.text(<<~SVG, type: 'image/svg+xml')
          <svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" viewBox="0 0 #{width} #{height}">
          <rect width="100%" height="100%" fill="#e4e4e4"/>
          <text x="50%" y="50%" font-family="sans-serif" font-size="#{[width / 20, 6].max}" fill="#555" text-anchor="middle">#{HTML.escape(text)}</text>
          </svg>
        SVG
      end

      def file(name, content)
        return Response.text('', status: 404) unless content

        type = CONTENT_TYPES.fetch(File.extname(name).delete_prefix('.').downcase, 'application/octet-stream')
        type += '; charset=utf-8' if type.start_with?('text/') || type == 'application/json'
        Response.text(content, type: type)
      end

      # --- The simulator's own routes

      def control(request, name)
        case name
        when 'report' then Response.json({ 'sample_data' => @data.from_sample, 'not_simulated' => @report.to_a })
        when 'reset'
          return Response.json({ 'error' => 'Use POST' }, status: 405) unless request.verb == 'POST'

          reset
          Response.json({ 'reset' => true }).tap { |response| response.headers['Set-Cookie'] = "#{COOKIE}=; Path=/; Max-Age=0" }
        when 'login' then control_login(request)
        when 'blocked' then blocked(request)
        else Response.json({ 'error' => 'Unknown route. There are report, reset and login.' }, status: 404)
        end
      end

      # Logs in without a form: any customer of the data by email, or the first one.
      def control_login(request)
        email = input(request)['email']
        account = email ? @accounts.find { |customer| customer['email'] == email } : @accounts.first
        return Response.json({ 'error' => 'No such customer' }, status: 404) unless account

        request.session.customer = copy(account)
        Response.redirect(Catalog.new(@data, request, @report).url('/account'))
      end

      def blocked(request)
        details = request.params['csp-report'] || {}
        page = URI(details['document-uri'].to_s).path
        @report.add('external request', details['blocked-uri'].to_s, page.empty? ? '/' : page)
        Response.text('', status: 204)
      rescue URI::InvalidURIError
        Response.text('', status: 400)
      end
    end

    # form.errors: a list of field names that also has messages and translated_fields.
    class FormErrors < Liquid::Drop
      include Enumerable

      def initialize(messages)
        super()
        @messages = messages
      end

      attr_reader :messages

      def translated_fields = @messages.keys.to_h { |name| [name, name.tr('_', ' ').capitalize] }
      def each(&) = @messages.keys.each(&)
      def size = @messages.size
      def liquid_method_missing(name) = @messages[name]
    end
  end
end

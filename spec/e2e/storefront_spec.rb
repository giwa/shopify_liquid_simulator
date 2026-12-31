# frozen_string_literal: true

require 'ferrum'
require 'shopify_liquid_simulator/server'

# Shops in the fixture theme with a real browser. No request may leave the machine.
RSpec.describe 'a theme in a browser', :e2e do
  before(:all) do
    @server = ShopifyLiquidSimulator::Server.new(theme: File.expand_path('../fixtures/theme', __dir__), port: 0).start
    # Any host but the server's fails to resolve, also for the browser's own requests.
    options = { 'host-resolver-rules' => 'MAP * ~NOTFOUND , EXCLUDE 127.0.0.1', 'disable-background-networking' => nil }
    options['no-sandbox'] = nil if ENV['CI']
    @browser = Ferrum::Browser.new(browser_options: options, timeout: 15, process_timeout: 30)
  end

  after(:all) do
    @browser&.quit
    @server&.stop
  end

  before { simulator('reset') }

  let(:page) { @browser.contexts.create.create_page }

  after do
    hosts = page.network.traffic.map { |exchange| URI(exchange.url) }.select { |uri| uri.scheme.start_with?('http') }.map(&:host).uniq
    page.close
    expect(hosts).to eq(['127.0.0.1'])
  end

  def simulator(action)
    Net::HTTP.post(URI("#{@server.url}/__simulator__/#{action}"), '')
  end

  def visit(path)
    page.go_to("#{@server.url}#{path}")
    page.network.wait_for_idle
  end

  # nil while the browser is on its way to another page.
  def text(selector)
    page.at_css(selector)&.text&.strip
  rescue Ferrum::NodeNotFoundError, Ferrum::NoExecutionContextError
    nil
  end

  def click(selector) = page.at_css(selector).scroll_into_view.click

  def eventually(expected)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    sleep 0.02 until (actual = yield) == expected || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    expect(actual).to eq(expected)
  end

  # Follows a link and waits for the scripts of the page behind it.
  def follow(selector, to:, shows:)
    click(selector)
    eventually(shows) { text(to) }
    page.network.wait_for_idle
  end

  def fill(selector, value)
    page.at_css(selector).focus.type(value)
  end

  it 'shows the home page with its images, styles and scripts' do
    visit('/')
    expect(text('h1')).to eq('Welcome to Sample Shop')
    expect(page.css('.card').map { |card| card.at_css('span').text }).to eq(['Sample Mug', 'Sample Tee', 'Sample Tote', 'Sample Poster'])
    expect(page.evaluate('Array.from(document.images).every((image) => image.complete && image.naturalWidth > 0)')).to be(true)
    expect(page.evaluate("getComputedStyle(document.querySelector('button')).backgroundColor")).to eq('rgb(136, 68, 34)')
    expect(page.evaluate('document.documentElement.dataset.header')).to eq('ready')
  end

  it 'adds a product to the cart and changes the quantity' do
    visit('/')
    follow('.card', to: 'h1', shows: 'Sample Mug')

    click('button[name=add]')
    eventually('Added Sample Mug - Red') { text('#message') }
    expect(text('#cart-count')).to eq('1')

    follow('#cart-link', to: '.line a', shows: 'Sample Mug - Red')

    page.execute("const input = document.querySelector('.line input'); input.value = 3; input.dispatchEvent(new Event('change', { bubbles: true }))")
    eventually('$54.00') { text('#total') }
    eventually('3') { text('#cart-count') }

    visit('/cart')
    expect(page.at_css('.line input').value).to eq('3')
  end

  it 'adds a product with a selling plan, changes the plan and removes it' do
    choose = lambda do |selector, value|
      page.execute("const select = document.querySelector('#{selector}'); select.value = '#{value}'; " \
                   "select.dispatchEvent(new Event('change', { bubbles: true }))")
    end
    visit('/products/sample-notebook')
    choose.call('[name=selling_plan]', 800_101)
    click('button[name=add]')
    eventually('Added Sample Notebook') { text('#message') }

    follow('#cart-link', to: '.plan', shows: 'Every month, 10% off')
    expect(text('#total')).to eq('$8.10')

    choose.call('[data-plan-line]', 800_102)
    eventually('Every 3 months, $0.50 off') { text('.plan') }
    expect(text('#total')).to eq('$8.50')

    choose.call('[data-plan-line]', '')
    eventually('$9.00') { text('#total') }
    expect(text('.plan')).to be_nil
  end

  it 'logs a customer in and shows the account page' do
    visit('/account')
    expect(page.current_url).to end_with('/account/login')

    fill('main [type=email]', 'taylor@example.com')
    fill('main [type=password]', 'password')
    click('main button')
    eventually('Hello Taylor') { text('main h1') }
    expect(page.css('.order').map { |row| row.css('td').map(&:text) }).to eq([['#1002', '$41.00'], ['#1001', '$25.00']])
  end

  it 'forgets the cart and the customer when it is reset' do
    visit('/__simulator__/login')
    visit('/cart/add?id=100101')
    expect(text('#total')).to eq('$18.00')

    simulator('reset')
    visit('/cart')
    expect(text('#empty')).to eq('Your cart is empty')
    visit('/account')
    expect(text('main h1')).to eq('Log in')
  end

  it 'blocks and reports requests to other hosts' do
    visit('/')
    page.execute("const script = document.createElement('script'); script.src = 'https://example.com/x.js'; document.head.append(script)")
    eventually(true) do
      report = JSON.parse(Net::HTTP.get(URI("#{@server.url}/__simulator__/report")))
      report['not_simulated'].any? { |entry| entry.values_at('kind', 'name') == ['external request', 'https://example.com/x.js'] }
    end
    page.network.clear(:traffic)
    visit('/')
  end
end

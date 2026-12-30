# frozen_string_literal: true

require 'webrick'
require 'shopify_liquid_simulator'
%w[report theme store_data drops cart facets settings tags catalog search page_renderer request app].each do |name|
  require "shopify_liquid_simulator/server/#{name}"
end

module ShopifyLiquidSimulator
  # Serves a theme on localhost with mock data.
  #
  #   server = ShopifyLiquidSimulator::Server.new(theme: 'path/to/theme', port: 0).start
  #   server.url # => "http://127.0.0.1:50123"
  #   server.stop
  class Server
    attr_reader :app

    # port 0 picks a free one. data is a directory in the format of docs/data-format.md.
    def initialize(theme:, data: nil, host: '127.0.0.1', port: 9292, log: nil, allow_external: false)
      @app = App.new(theme: theme, data: data, log: log, allow_external: allow_external)
      @http = WEBrick::HTTPServer.new(BindAddress: host, Port: port, AccessLog: [], Logger: WEBrick::Log.new($stderr, WEBrick::Log::FATAL))
      @http.mount_proc('/') { |request, response| handle(request, response) }
    end

    def url
      host = @http.config[:BindAddress]
      "http://#{host.include?(':') ? "[#{host}]" : host}:#{@http.listeners.first.addr[1]}"
    end

    # Serves in the background.
    def start
      @thread = Thread.new { @http.start }
      self
    end

    # Serves until stop is called or the process is interrupted.
    def run = @http.start

    def stop
      @http.shutdown
      @thread&.join
    end

    private

    def handle(request, response)
      answer = @app.call(verb: request.request_method, path: request.path, host: request['host'] || url.delete_prefix('http://'),
                         query: URI.decode_www_form(request.query_string.to_s), params: body(request),
                         headers: request.header.transform_values(&:first), cookies: request.cookies.to_h { |cookie| [cookie.name, cookie.value] })
      response.status = answer.status
      answer.headers.each { |name, value| response[name] = value }
      response.body = answer.body
    rescue StandardError => e
      warn "#{request.request_method} #{request.path}: #{e.full_message(highlight: false)}"
      response.status = 500
      response['Content-Type'] = 'text/plain; charset=utf-8'
      response.body = "The simulator failed: #{e.class}: #{e.message}"
    end

    def body(request)
      type = request.content_type.to_s
      text = request.body.to_s
      return {} if text.empty?
      return JSON.parse(text) if type.match?(%r{\Aapplication/([\w-]+\+)?(json|csp-report)})
      return Request.nested(multipart(request)) if type.start_with?('multipart/')

      Request.nested(URI.decode_www_form(text.dup.force_encoding('UTF-8')))
    rescue JSON::ParserError, ArgumentError, WEBrick::HTTPStatus::LengthRequired # a POST without a body, as curl -X POST sends it
      {}
    end

    def multipart(request)
      request.query.flat_map do |name, value|
        texts = []
        value.each_data { |data| texts << data.to_s.dup.force_encoding('UTF-8') }
        texts.map { |text| [name, text] }
      end
    end
  end
end

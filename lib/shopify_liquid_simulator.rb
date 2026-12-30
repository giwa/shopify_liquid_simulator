# frozen_string_literal: true

require 'liquid'
require 'shopify_liquid_simulator/render'
require 'shopify_liquid_simulator/filters'
require 'shopify_liquid_simulator/tags'

module ShopifyLiquidSimulator
  # Tags that need nothing but the template itself. Tags that need a theme
  # directory (section, sections, content_for, block) are not registered here.
  TAGS = {
    'render' => Render,
    'include' => Include,
    'form' => Tags::Form,
    'paginate' => Tags::Paginate,
    'style' => Tags::Style,
    'stylesheet' => Tags::Discarded,
    'javascript' => Tags::Discarded,
    'schema' => Tags::Discarded,
    'layout' => Tags::Layout,
    'partial' => Tags::Partial
  }.freeze

  def self.register_tags(environment = Liquid::Environment.default)
    TAGS.each { |name, tag| environment.register_tag(name, tag) }
    environment.register_filter(Filters)
  end

  # Tells the host about something that is only approximated or not simulated.
  # The host listens by passing a callable as the :unsupported register.
  def self.unsupported(context, kind, name)
    listener = context.registers[:unsupported] if context
    listener&.call(kind, name)
  end
end

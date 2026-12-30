# frozen_string_literal: true

require 'shopify_liquid_simulator'
require 'liquid'

RSpec::Matchers.define_negated_matcher :not_include, :include

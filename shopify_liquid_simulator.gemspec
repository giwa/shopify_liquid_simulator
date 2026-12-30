# frozen_string_literal: true

Gem::Specification.new do |s|
  s.name        = 'shopify_liquid_simulator'
  s.version     = '0.1.3'
  s.summary     = 'Shopify Liquid simulator'
  s.description = 'Simulate Shopify Liquid for testing purposes'
  s.authors     = ['Ken Takagiwa']
  s.email       = 'ugw.gi.world@gmail.com'
  s.files       = Dir['lib/**/*', 'exe/*', 'sample_data/**/*', 'docs/*', 'README.md', 'CHANGELOG.md']
  s.bindir      = 'exe'
  s.executables = ['shopify_liquid_simulator']
  s.homepage    = 'https://github.com/giwa/shopify_liquid_simulator'
  s.license     = 'MIT'
  s.metadata    = { 'rubygems_mfa_required' => 'true' }
  s.required_ruby_version = '>= 3.1'
  # liquid requires base64 without declaring it, and Ruby 3.4 stopped shipping it as a default gem.
  s.add_dependency 'base64', '~> 0.2'
  s.add_dependency 'liquid', '~> 5.14'
  s.add_dependency 'webrick', '~> 1.9'
end

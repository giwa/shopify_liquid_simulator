# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'README status table' do
  environment = Liquid::Environment.build { |env| ShopifyLiquidSimulator.register_tags(env) }
  filters = environment.filter_method_names
  gem_only = Liquid::Environment.build

  rows = File.readlines(File.join(__dir__, '../README.md')).filter_map do |line|
    cells = line.split('|').map(&:strip)
    cells[1, 4] if %w[tag filter].include?(cells[2])
  end

  it 'covers the whole reference' do
    expect(rows.group_by { |row| row[1] }.transform_values(&:size)).to eq('tag' => 31, 'filter' => 154)
  end

  rows.each do |name, category, in_gem, status|
    next if name == 'liquid' # built into Liquid's parser, not registered

    it "is right about the #{name} #{category}" do
      known = category == 'tag' ? environment.tag_for_name(name) : filters.include?(name)
      upstream = category == 'tag' ? gem_only.tag_for_name(name) : gem_only.filter_method_names.include?(name)
      expect([known ? true : false, upstream ? true : false]).to eq([!status.empty?, !in_gem.empty?])
    end
  end
end

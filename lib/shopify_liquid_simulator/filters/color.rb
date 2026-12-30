# frozen_string_literal: true

module ShopifyLiquidSimulator
  module Filters
    # A color setting, or the result of a filter that changes a color. Prints as CSS.
    # https://shopify.dev/docs/api/liquid/objects/color
    class ColorDrop < Liquid::Drop
      def initialize(color)
        super()
        @text = color.to_s
        @color = ColorFilters::Color.parse(@text)
      end

      def red = @color.red.round
      def green = @color.green.round
      def blue = @color.blue.round
      def alpha = @color.alpha.to_f
      def rgb = "#{red} #{green} #{blue}"
      def rgba = "#{rgb} / #{alpha}"
      def hue = @color.hsl[0].round
      def saturation = @color.hsl[1].round
      def lightness = @color.hsl[2].round
      def chroma = @color.oklch[1].round(3)
      def color_space = 'srgb'

      def oklch
        lightness, chroma, hue = @color.oklch
        "#{(lightness * 100).round}% #{chroma.round(3)} #{hue.round}"
      end

      def oklcha = "#{oklch} / #{alpha}"
      def to_s = @text
      alias to_str to_s
      def to_json(*) = JSON.generate(@text)
      def ==(other) = other.to_s == @text
    end

    module ColorFilters
      # r, g, b in 0..255 and alpha in 0..1, all possibly fractional.
      Color = Struct.new(:red, :green, :blue, :alpha) do
        def self.parse(value)
          text = value.to_s.strip.downcase
          case text
          when /\A#?(\h{3,4})\z/ then from_hex(::Regexp.last_match(1).gsub(/./) { |char| char * 2 })
          when /\A#?(\h{6}|\h{8})\z/ then from_hex(::Regexp.last_match(1))
          when /\A(rgb|hsl)a?\((.*)\)\z/
            kind = ::Regexp.last_match(1)
            a, b, c, alpha = ::Regexp.last_match(2).scan(/[\d.]+/).map(&:to_f)
            kind == 'rgb' ? new(a, b, c, alpha || 1.0) : from_hsl(a, b, c, alpha || 1.0)
          else raise Liquid::ArgumentError, "invalid color '#{value}'"
          end
        end

        def self.from_hex(hex)
          red, green, blue, alpha = hex.scan(/../).map { |pair| pair.to_i(16) }
          new(red, green, blue, alpha ? (alpha / 255.0).round(2) : 1.0)
        end

        # hue in degrees, saturation and lightness in percent
        def self.from_hsl(hue, saturation, lightness, alpha)
          s = saturation / 100.0
          l = lightness / 100.0
          chroma = s * [l, 1 - l].min
          channels = [0, 8, 4].map do |n|
            k = (n + (hue / 30.0)) % 12
            255 * (l - (chroma * [k - 3, 9 - k, 1].min.clamp(-1, 1)))
          end
          new(*channels, alpha)
        end

        def rgb = [red, green, blue]

        def hsl
          r, g, b = rgb.map { |channel| channel / 255.0 }
          max = [r, g, b].max
          min = [r, g, b].min
          lightness = (max + min) / 2
          delta = max - min
          return [0.0, 0.0, lightness * 100] if delta.zero?

          saturation = delta / (1 - ((2 * lightness) - 1).abs)
          hue = if max == r then ((g - b) / delta) % 6
                elsif max == g then ((b - r) / delta) + 2
                else ((r - g) / delta) + 4
                end
          [hue * 60, saturation * 100, lightness * 100]
        end

        def with_hsl(index, value)
          parts = hsl
          parts[index] = index.zero? ? value % 360 : value.clamp(0, 100)
          self.class.from_hsl(*parts, alpha)
        end

        def brightness = ((red * 299) + (green * 587) + (blue * 114)) / 1000.0

        # https://www.w3.org/TR/WCAG20/#relativeluminancedef
        def luminance
          0.2126.*(linear[0]) + 0.7152.*(linear[1]) + 0.0722.*(linear[2])
        end

        def linear
          rgb.map { |channel| (c = channel / 255.0) <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
        end

        # https://www.w3.org/TR/css-color-4/#color-conversion-code
        def oklch
          r, g, b = linear
          l = Math.cbrt((0.4122214708 * r) + (0.5363325363 * g) + (0.0514459929 * b))
          m = Math.cbrt((0.2119034982 * r) + (0.6806995451 * g) + (0.1073969566 * b))
          s = Math.cbrt((0.0883024619 * r) + (0.2817188376 * g) + (0.6299787005 * b))
          x = (1.9779984951 * l) - (2.4285922050 * m) + (0.4505937099 * s)
          y = (0.0259040371 * l) + (0.7827717662 * m) - (0.8086757660 * s)
          lightness = (0.2104542553 * l) + (0.7936177850 * m) - (0.0040720468 * s)
          [lightness, Math.hypot(x, y), (Math.atan2(y, x) * 180 / Math::PI) % 360]
        end

        def alpha_text = alpha.to_f.round(2).to_s.delete_suffix('.0')

        def to_hex = "##{rgb.map { |channel| channel.round.to_s(16).rjust(2, '0') }.join}"

        def to_rgb
          list = rgb.map(&:round).join(', ')
          alpha == 1 ? "rgb(#{list})" : "rgba(#{list}, #{alpha_text})"
        end

        def to_s = alpha == 1 ? to_hex : to_rgb
      end

      COMPONENTS = %w[red green blue alpha].freeze
      HSL_COMPONENTS = %w[hue saturation lightness].freeze

      def color_to_hex(input) = Color.parse(input).to_hex
      def color_to_rgb(input) = Color.parse(input).to_rgb

      def color_to_hsl(input)
        color = Color.parse(input)
        hue, saturation, lightness = color.hsl.map(&:round)
        list = "#{hue}, #{saturation}%, #{lightness}%"
        color.alpha == 1 ? "hsl(#{list})" : "hsla(#{list}, #{color.alpha_text})"
      end

      def color_to_oklch(input)
        color = Color.parse(input)
        lightness, chroma, hue = color.oklch
        "oklch(#{(lightness * 100).round}% #{chroma.round(2)} #{hue.round} / #{color.alpha.to_f.round(2)})"
      end

      def hex_to_rgba(input, alpha = 1)
        "rgba(#{Color.parse(input).rgb.map(&:round).join(',')},#{alpha})"
      end

      def color_extract(input, component)
        color = Color.parse(input)
        return color[component] if COMPONENTS.include?(component)

        color.hsl[hsl_index(component)].round
      end

      def color_modify(input, component, value)
        color = Color.parse(input)
        number = Liquid::Utils.to_number(value)
        return ColorDrop.new(color.with_hsl(hsl_index(component), number)) unless COMPONENTS.include?(component)

        color[component] = number.clamp(0, component == 'alpha' ? 1 : 255)
        ColorDrop.new(color)
      end

      def color_lighten(input, percent) = shift_hsl(input, 'lightness', percent)
      def color_darken(input, percent) = shift_hsl(input, 'lightness', -percent)
      def color_saturate(input, percent) = shift_hsl(input, 'saturation', percent)
      def color_desaturate(input, percent) = shift_hsl(input, 'saturation', -percent)

      def color_mix(input, other, percent)
        weight = percent / 100.0
        mixed = Color.parse(input).to_a.zip(Color.parse(other).to_a).map { |a, b| (a * weight) + (b * (1 - weight)) }
        ColorDrop.new(Color.new(*mixed))
      end

      def color_brightness(input) = Color.parse(input).brightness.round(2)

      def brightness_difference(input, other)
        (Color.parse(input).brightness - Color.parse(other).brightness).abs.round
      end

      def color_difference(input, other)
        Color.parse(input).rgb.zip(Color.parse(other).rgb).sum { |a, b| (a - b).abs }.round
      end

      def color_contrast(input, other)
        dark, light = [Color.parse(input).luminance, Color.parse(other).luminance].sort
        ((light + 0.05) / (dark + 0.05)).round(1)
      end

      private

      def hsl_index(component)
        HSL_COMPONENTS.index(component) || raise(Liquid::ArgumentError, "invalid color component '#{component}'")
      end

      def shift_hsl(input, component, amount)
        color = Color.parse(input)
        index = hsl_index(component)
        ColorDrop.new(color.with_hsl(index, color.hsl[index] + amount))
      end
    end
  end
end

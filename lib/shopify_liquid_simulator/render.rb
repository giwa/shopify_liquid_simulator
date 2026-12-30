# frozen_string_literal: true

module ShopifyLiquidSimulator
  # Feeds snippets from Render.snippet_provider to Liquid's own render and
  # include tags, unless the host configured a file system of its own.
  module ProvidedSnippets
    module FileSystem
      def self.read_template_file(name)
        Render.snippet_provider.call(name) ||
          raise(Liquid::FileSystemError, "Could not find asset snippets/#{name}.liquid")
      end
    end

    def render_to_output_buffer(context, output)
      context.registers[:file_system] = FileSystem if context.registers[:file_system].instance_of?(Liquid::BlankFileSystem)
      super
    end
  end

  class Render < Liquid::Render
    include ProvidedSnippets

    class << self
      attr_writer :snippet_provider

      def snippet_provider
        @snippet_provider ||= method(:default_snippet_provider)
      end

      private

      def default_snippet_provider(name)
        File.read(File.join('snippets', "#{name}.liquid"))
      rescue Errno::ENOENT
        nil
      end
    end
  end

  class Include < Liquid::Include
    include ProvidedSnippets
  end
end

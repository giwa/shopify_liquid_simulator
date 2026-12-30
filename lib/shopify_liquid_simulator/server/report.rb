# frozen_string_literal: true

module ShopifyLiquidSimulator
  class Server
    # What a theme asked for and didn't get. Each entry is logged once, and all
    # of them are served at /__simulator__/report.
    class Report
      def initialize(log)
        @log = log
        @mutex = Mutex.new
        @entries = {}
      end

      def add(kind, name, path)
        @mutex.synchronize do
          entry = @entries[[kind, name]]
          unless entry
            entry = @entries[[kind, name]] = { 'kind' => kind, 'name' => name, 'count' => 0, 'paths' => [] }
            @log&.puts("[not simulated] #{kind}: #{name} (#{path})")
          end
          entry['count'] += 1
          entry['paths'] |= [path] if entry['paths'].size < 20
        end
      end

      def clear = @mutex.synchronize { @entries.clear }
      def to_a = @mutex.synchronize { @entries.values.map(&:dup) }.sort_by { |entry| entry.values_at('kind', 'name') }
    end
  end
end

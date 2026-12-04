module Api
  module V1
    # Liveness/readiness probes and a minimal Prometheus text exposition.
    class HealthController < ApplicationController
      allow_unauthenticated_access

      def live = render_ok(status: "ok")

      def ready
        database, redis, ready = SystemHealth.checks
        result = { database: database[:status], redis: redis[:status] }
        raise ApiError::NotReady, result.to_json unless ready
        render_ok result.merge(status: "ok")
      end

      # ponytail: hand-rolled gauges; add prometheus-client when you need
      # histograms or labels.
      def metrics
        pool = ActiveRecord::Base.connection_pool.stat
        gc = GC.stat
        gauges = {
          "process_uptime_seconds" => [ "Process uptime.", SystemHealth.uptime_seconds ],
          "ruby_threads" => [ "Live Ruby threads.", Thread.list.size ],
          "ruby_heap_live_slots" => [ "Live object slots on the Ruby heap.", gc[:heap_live_slots] ],
          "ruby_gc_cycles_total" => [ "Completed GC cycles.", gc[:count] ],
          "db_pool_acquired_conns" => [ "Database connections in use.", pool[:busy] ],
          "db_pool_idle_conns" => [ "Idle database connections.", pool[:idle] ],
          "db_pool_total_conns" => [ "Open database connections.", pool[:connections] ]
        }
        body = gauges.map { |name, (help, value)| "# HELP #{name} #{help}\n# TYPE #{name} gauge\n#{name} #{value}\n" }.join
        render plain: body, content_type: "text/plain; version=0.0.4; charset=utf-8"
      end
    end
  end
end

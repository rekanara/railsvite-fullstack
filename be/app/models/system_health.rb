require "timeout"

# Dependency probes for /health/ready and /system/status.
module SystemHealth
  STARTED_AT = Time.current

  module_function

  # Returns [database, redis, ready]. Not ready when the database is down,
  # or Redis is configured and down.
  def checks
    database = probe { ActiveRecord::Base.connection.select_value("SELECT 1") }
    redis_url = Rails.configuration.app.redis_url
    redis = redis_url ? probe { Redis.new(url: redis_url, timeout: 2).then { |r| r.ping.tap { r.close } } } : { status: "down", latencyMs: nil }
    [ database, redis, database[:status] == "up" && (redis_url.nil? || redis[:status] == "up") ]
  end

  def probe
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Timeout.timeout(2) { yield }
    { status: "up", latencyMs: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round }
  rescue StandardError, Timeout::Error
    { status: "down", latencyMs: nil }
  end

  def uptime_seconds = (Time.current - STARTED_AT).to_i
end

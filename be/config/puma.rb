threads_count = ENV.fetch("RAILS_MAX_THREADS", 5)
threads threads_count, threads_count
port ENV.fetch("APP_PORT", 3000)
plugin :tmp_restart
# Runs the Solid Queue supervisor (jobs + daily cleanup) inside Puma, so one
# process is enough. Set SOLID_QUEUE_IN_PUMA=false when running bin/jobs separately.
plugin :solid_queue unless ENV["SOLID_QUEUE_IN_PUMA"] == "false"
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

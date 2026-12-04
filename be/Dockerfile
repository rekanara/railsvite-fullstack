# Production image. `docker run IMAGE` serves the API (Solid Queue runs inside
# Puma); `docker run IMAGE migrate` / `seed` run the matching rails tasks.
FROM ruby:4.0.10-slim AS build
RUN apt-get update -qq && apt-get install -y --no-install-recommends build-essential libpq-dev libyaml-dev && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT="development:test" BUNDLE_PATH=/usr/local/bundle
COPY Gemfile Gemfile.lock ./
RUN bundle install && rm -rf /usr/local/bundle/cache
COPY . .
RUN mkdir -p tmp/pids log && bundle exec bootsnap precompile app/ lib/

FROM ruby:4.0.10-slim
RUN apt-get update -qq && apt-get install -y --no-install-recommends libpq5 libyaml-0-2 && rm -rf /var/lib/apt/lists/* \
  && useradd --create-home --uid 1000 rails
WORKDIR /app
ARG VERSION=
ENV RAILS_ENV=production BUNDLE_DEPLOYMENT=1 BUNDLE_WITHOUT="development:test" BUNDLE_PATH=/usr/local/bundle APP_VERSION=${VERSION}
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build --chown=rails:rails /app /app
USER rails
EXPOSE 3000
HEALTHCHECK --interval=10s --timeout=5s --start-period=20s --retries=3 \
  CMD ["ruby", "-rnet/http", "-e", "exit Net::HTTP.get_response(URI(\"http://localhost:#{ENV.fetch('APP_PORT', 3000)}/api/v1/health\")).is_a?(Net::HTTPSuccess)"]
ENTRYPOINT ["bin/docker-entrypoint"]

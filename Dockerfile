# syntax=docker/dockerfile:1
# check=error=true

# This Dockerfile is designed for production, not development. Use with Kamal or build'n'run by hand:
# docker build -t my_rails_app .
# docker run -d -p 80:80 -e RAILS_MASTER_KEY=<value from config/master.key> --name my_rails_app my_rails_app

# For a containerized dev environment, see Dev Containers: https://guides.rubyonrails.org/getting_started_with_devcontainer.html

# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=3.4.4
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

# Rails app lives here
WORKDIR /rails

# Install base packages
# Add 'dos2unix' to the installation list to handle Windows line endings
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips postgresql-client dos2unix && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Set production environment
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development"

# Throw-away build stage to reduce size of final image
FROM base AS build

# Install packages needed to build gems
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Install application gems
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# Copy application code
COPY . .

# Precompile bootsnap code for faster boot times
RUN bundle exec bootsnap precompile app/ lib/

# Adjust binfiles for Linux environment:
# 1. Convert Windows line endings to Unix line endings using dos2unix for all files in 'bin/'.
# 2. Make all files in 'bin/' executable.
# 3. Robustly replace 'ruby.exe' with 'ruby' and fix Windows-style Ruby paths in all 'bin/' scripts.
RUN find bin/ -type f -print0 | xargs -0 dos2unix && \
    chmod +x bin/* && \
    # Replace '/usr/bin/env ruby.exe' with '/usr/bin/env ruby' in shebang lines
    find bin/ -type f -exec sed -i '1s|^#!.*/env ruby\.exe|#!/usr/bin/env ruby|' {} \; && \
    # Replace hardcoded Windows ruby paths (e.g., C:\Ruby...) with generic /usr/bin/env ruby
    find bin/ -type f -exec sed -i 's|C:\\Ruby[^/]*/bin/ruby\.exe|/usr/bin/env ruby|g' {} \; && \
    # General replacement for any other 'ruby.exe' occurrences
    find bin/ -type f -exec sed -i 's|ruby\.exe|ruby|g' {} \;

# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile




# Final stage for app image
FROM base

# Copy built artifacts: gems, application
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

# Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp
USER 1000:1000

# Entrypoint prepares the database.
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

# Start server directly with Puma binding to 0.0.0.0 on port 80.
# We're removing 'thrust' to simplify the process and avoid potential conflicts.
EXPOSE 80
CMD ["./bin/rails", "server", "-b", "0.0.0.0", "-p", "80"]

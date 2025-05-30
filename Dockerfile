# syntax=docker/dockerfile:1
ARG RUBY_VERSION=3.4.2
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

# Instala pacotes essenciais
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      curl \
      libjemalloc2 \
      libvips \
      postgresql-client \
      nodejs \
      yarn && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test"

FROM base AS build

# Instala pacotes para compilar gems nativas
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential \
      git \
      libpq-dev \
      libyaml-dev \
      pkg-config && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives

# Copia Gemfile e instala gems
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# Copia o código da aplicação
COPY . .

# Precompile bootsnap
RUN bundle exec bootsnap precompile app/ lib/

# Executa build do Importmap (se existir)
RUN if [ -f ./bin/importmap ]; then \
      echo "==> Executando build do Importmap"; \
      RAILS_ENV=production ./bin/importmap pin; \
    fi

# Executa build do Webpacker (se existir)
RUN if [ -f ./bin/webpack ]; then \
      echo "==> Executando build do Webpacker"; \
      RAILS_ENV=production ./bin/webpack; \
    fi

RUN if [ -f ./bin/importmap ]; then \
    echo "==> Pinando controllers"; \
    RAILS_ENV=production ./bin/importmap pin_all_from "app/javascript/controllers" under: "controllers"; \
    echo "==> Executando build do Importmap"; \
    RAILS_ENV=production ./bin/importmap json:build; \
  fi

# Pré-compila os assets
RUN echo "==> Executando precompile dos assets" && \
    SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production ./bin/rails assets:precompile

FROM base

# Copia as gems e o código pré-compilado
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

# Cria usuário não-root
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp public

USER 1000:1000

ENTRYPOINT ["/rails/bin/docker-entrypoint"]

EXPOSE 80

# Usa o servidor Puma por padrão
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]

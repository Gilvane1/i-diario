ARG RUBY_VERSION=2.7.8

# Debian 11 (bullseye) é a única base viável para o Ruby 2.7: não há imagem
# oficial ruby:2.7.x para bookworm e o 2.7 não compila com OpenSSL 3.
# Suporte regular encerrado em 14/08/2024 e LTS em 31/08/2026: a base não recebe
# mais correção de segurança. 2.7.8/bullseye é degrau para o Ruby 3, não destino.
FROM ruby:${RUBY_VERSION}-slim-bullseye

ARG GEM_VERSION=3.3.22
ARG BUNDLER_VERSION=2.4.22

ENV APP_PATH /app
ENV BUNDLE_PATH /box

# Fora de suporte, o bullseye sai dos mirrors principais para o archive.debian.org
# em data não anunciada — build com cache de layer não percebe, build do zero quebra
# no apt-get update. A cascata cobre os três estados possíveis (mirrors servindo tudo;
# archive sem o bullseye-security; archive completo), então o build não depende de
# qual deles é o do dia.
# Quarto estado (visto em 29/11/2026): o mirror ainda serve o índice, mas os
# pacotes do bullseye-security já dão 404. Por isso a instalação também entra na
# cascata: se falhar, troca para o archive e tenta de novo.
ENV APT_PKGS="build-essential git libpq-dev shared-mime-info imagemagick curl"
RUN set -e; \
    if ! { apt-get update -qq && apt-get install -y $APT_PKGS; }; then \
      sed -i 's|http://deb.debian.org|http://archive.debian.org|g' /etc/apt/sources.list; \
      echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99archive; \
      if ! { apt-get update -qq --allow-releaseinfo-change && apt-get install -y $APT_PKGS; }; then \
        sed -i '/-security/d' /etc/apt/sources.list; \
        apt-get update -qq --allow-releaseinfo-change; \
        apt-get install -y $APT_PKGS; \
      fi; \
    fi

# Install Node.js 22 LTS via NodeSource (replaces Debian's outdated Node 10.x)
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y nodejs

RUN apt-get clean
RUN npm i -g yarn
RUN gem update --system ${GEM_VERSION}
RUN gem install bundler -v ${BUNDLER_VERSION}

RUN mkdir $APP_PATH

WORKDIR $APP_PATH

#!/usr/bin/env bash
# shellcheck shell=bash

set -eax

echo "Running install..."

ARCH="$(uname --machine)"

# renovate: datasource=github-tags depName=bazelbuild/bazelisk
BAZELISK_VERSION="v1.31.0"
# renovate: datasource=github-tags depName=bazelbuild/buildtools
BUILDTOOLS_VERSION="v10.3.0"
# renovate: datasource=github-tags depName=withered-magic/starpls
STARPLS_VERSION="v0.1.22"
# renovate: datasource=github-tags depName=aspect-build/aspect-cli
ASPECT_CLI_VERSION="v2026.51.20"
# renovate: datasource=github-tags depName=dprint/dprint
DPRINT_VERSION="0.67.2"
# renovate: datasource=github-tags depName=jonathanrainer/ghafmt
GHAFMT_VERSION="v0.2.1"

if [[ $ARCH == "arm64" ]] || [[ $ARCH == "aarch64" ]]; then
  curl "https://github.com/bazelbuild/bazelisk/releases/download/${BAZELISK_VERSION}/bazelisk-linux-arm64" -Lo /usr/local/bin/bazel
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/buildifier-linux-arm64" -Lo /usr/local/bin/buildifier
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/buildozer-linux-arm64" -Lo /usr/local/bin/buildozer
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/unused_deps-linux-arm64" -Lo /usr/local/bin/unused_deps
  curl "https://github.com/withered-magic/starpls/releases/download/${STARPLS_VERSION}/starpls-linux-aarch64" -Lo /usr/local/bin/starpls
  curl "https://github.com/aspect-build/aspect-cli/releases/download/${ASPECT_CLI_VERSION}/aspect-cli-aarch64-unknown-linux-musl" -Lo /usr/local/bin/aspect
  curl "https://github.com/dprint/dprint/releases/download/${DPRINT_VERSION}/dprint-aarch64-unknown-linux-gnu.zip" -Lo /tmp/dprint.zip
  curl "https://github.com/jonathanrainer/ghafmt/releases/download/${GHAFMT_VERSION}/ghafmt-${GHAFMT_VERSION#v}-aarch64-unknown-linux-musl.tar.gz" -Lo /tmp/ghafmt.tar.gz

elif [[ $ARCH == "x86_64" ]]; then
  curl "https://github.com/bazelbuild/bazelisk/releases/download/${BAZELISK_VERSION}/bazelisk-linux-amd64" -Lo /usr/local/bin/bazel
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/buildifier-linux-amd64" -Lo /usr/local/bin/buildifier
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/buildozer-linux-amd64" -Lo /usr/local/bin/buildozer
  curl "https://github.com/bazelbuild/buildtools/releases/download/${BUILDTOOLS_VERSION}/unused_deps-linux-amd64" -Lo /usr/local/bin/unused_deps
  curl "https://github.com/withered-magic/starpls/releases/download/${STARPLS_VERSION}/starpls-linux-amd64" -Lo /usr/local/bin/starpls
  curl "https://github.com/aspect-build/aspect-cli/releases/download/${ASPECT_CLI_VERSION}/aspect-cli-x86_64-unknown-linux-musl" -Lo /usr/local/bin/aspect
  curl "https://github.com/dprint/dprint/releases/download/${DPRINT_VERSION}/dprint-x86_64-unknown-linux-gnu.zip" -Lo /tmp/dprint.zip
  curl "https://github.com/jonathanrainer/ghafmt/releases/download/${GHAFMT_VERSION}/ghafmt-${GHAFMT_VERSION#v}-x86_64-unknown-linux-musl.tar.gz" -Lo /tmp/ghafmt.tar.gz
else
  echo "Unknown arch $ARCH"
  exit 1
fi
unzip -o /tmp/dprint.zip dprint -d /usr/local/bin
tar -xzf /tmp/ghafmt.tar.gz -C /usr/local/bin ghafmt
rm /tmp/dprint.zip /tmp/ghafmt.tar.gz
chmod +x \
  /usr/local/bin/bazel \
  /usr/local/bin/buildifier \
  /usr/local/bin/buildozer \
  /usr/local/bin/unused_deps \
  /usr/local/bin/starpls \
  /usr/local/bin/aspect \
  /usr/local/bin/dprint \
  /usr/local/bin/ghafmt

apt update
apt install -y uuid-runtime

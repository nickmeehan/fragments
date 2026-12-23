#!/usr/bin/env bash
set -euo pipefail
version=6.4.4
sha256=d43c5cd756284117b617ffc7a2bfa262073c2777eb13c26ef5f2fc68b6e28ef6
swift --version 2> /dev/null | grep -qF "swift-$version-RELEASE" && command -v swift-format > /dev/null && exit 0

machine="$(. /etc/os-release && echo "$ID $VERSION_ID") $(uname -m)"
if [ "$machine" != "ubuntu 24.04 x86_64" ]; then
  echo "This installs Swift on Ubuntu 24.04 x86_64 only, and this is $machine." >&2
  echo "Install Swift $version from https://www.swift.org/install/linux with swift and swift-format on the PATH." >&2
  exit 1
fi

toolchain=$HOME/.local/share/swift-$version
if [ ! -x "$toolchain/usr/bin/swift" ]; then
  download=$(mktemp -d)
  trap 'rm -rf "$download"' EXIT
  release=swift-$version-RELEASE
  curl -fsSL --retry 2 -o "$download/swift.tar.gz" \
    "https://download.swift.org/swift-$version-release/ubuntu2404/$release/$release-ubuntu24.04.tar.gz"
  echo "$sha256  $download/swift.tar.gz" | sha256sum -c --quiet
  rm -rf "$toolchain.partial"
  mkdir -p "$toolchain.partial"
  tar -xzf "$download/swift.tar.gz" -C "$toolchain.partial" --strip-components=1
  rm -rf "$toolchain"
  mv "$toolchain.partial" "$toolchain"
fi

on_the_path=/usr/local/bin
if [ ! -w "$on_the_path" ]; then
  on_the_path=$HOME/.local/bin
  mkdir -p "$on_the_path"
fi
ln -sf "$toolchain/usr/bin/swift" "$toolchain/usr/bin/swiftc" "$toolchain/usr/bin/swift-format" "$on_the_path/"
echo "Swift $version is in $toolchain, linked from $on_the_path."

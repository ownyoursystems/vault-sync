#!/bin/sh
# Fails when web code, a dependency, or networking outside the Mac link appears.
set -eu
cd "$(dirname "$0")"
web='URLSession|URLRequest|CFNetwork|CFSocket|CFStream|WKWebView|SFSafariViewController|AsyncImage|import (WebKit|CloudKit|SafariServices|MultipeerConnectivity)|\.package\(|contentsOf: *URL\(string'
link='NWConnection|NWListener|NWBrowser|import Network'
if grep -rnE "$web" App Core/Sources Core/Package.swift --include='*.swift'; then
  echo "Web code or a dependency was found." >&2
  exit 1
fi
# The direct link to the user's own Mac is the only place that may open a connection.
if grep -rnE "$link" App Core/Sources --include='*.swift' | grep -v '^Core/Sources/VaultLink/'; then
  echo "Networking outside Core/Sources/VaultLink was found." >&2
  exit 1
fi
if grep -nE '^ +(url|github|exactVersion|from):' project.yml; then
  echo "A remote package was found." >&2
  exit 1
fi
echo "Local only: OK"

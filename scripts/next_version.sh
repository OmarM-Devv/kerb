#!/usr/bin/env bash
# Prints the version of the next release. VERSION holds the first two numbers
# (0.5 while Kerb is being tried out, 1.0 once it's in daily use); the third
# goes up by one with each release, from the v0.5.0 style tags.
set -euo pipefail
cd "$(dirname "$0")/.."
series="$(tr -d '[:space:]' < VERSION)"
[[ "$series" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "VERSION must look like 0.5, not '$series'" >&2; exit 1; }
tags="$(git ls-remote --tags --refs origin "refs/tags/v$series.*")"
last="$(sed -nE "s#.*refs/tags/v${series//./\\.}\.([0-9]+)\$#\1#p" <<< "$tags" | sort -n | tail -1)"
echo "$series.$(( ${last:--1} + 1 ))"

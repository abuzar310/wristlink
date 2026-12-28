#!/bin/bash
# pictures.sh SET: puts what a test left in shots/ on the "pictures" release, replacing that set.
set -euo pipefail
export GH_REPO="$GITHUB_REPOSITORY"
gh release view pictures >/dev/null 2>&1 || gh release create pictures --prerelease --latest=false \
  --title "Pictures from the test runs" --notes "From a virtual watch and iPhone, with made-up readings."
for old in $(gh release view pictures --json assets --jq '.assets[].name' | grep "^$1-" || true); do
  gh release delete-asset pictures "$old" --yes
done
cd shots
for f in *; do mv "$f" "$1-$f"; done
gh release upload pictures ./* --clobber

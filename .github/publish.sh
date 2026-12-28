#!/bin/bash
# Puts files on the "latest" release, replacing the ones with the same name.
set -euo pipefail
gh release view latest >/dev/null 2>&1 || gh release create latest --title "WristLink" --target "$GITHUB_SHA" \
  --notes "The newest builds. INSTALL.md in the repository says how to install them." || true
gh release upload latest "$@" --clobber

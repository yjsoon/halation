#!/bin/bash
# Prints a fingerprint of the sources the iOS tests compile, for the checkout
# given as $1. It reads files, not Git, so the Linux checkout and a Mac mirror
# of it (which has no .git) print the same value for the same sources.
ios_tree_fingerprint() {
  local sum="shasum -a 256"
  command -v sha256sum >/dev/null 2>&1 && sum="sha256sum"
  ( cd "$1" && find apps/ios -type f \
      \( -name '*.swift' -o -name 'project.pbxproj' -o -name 'howmuch-engine.js' -o -name '*.sql' \) \
      -not -path '*/build/*' -not -path '*/xcuserdata/*' -print0 \
    | LC_ALL=C sort -z | xargs -0 $sum | $sum | cut -c1-64 )
}

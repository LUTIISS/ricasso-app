#!/bin/bash
# The landing page as it goes out: with the real address where the sources say SITE_URL.
# Usage: ./Packaging/site.sh <domain> <empty folder>
set -euo pipefail
cd "$(dirname "$0")/.."
domain="${1:?the domain, without https}"
out="${2:?the folder to write to}"

mkdir -p "$out"
cp -R site/. "$out/"
find "$out" -name '*.html' -exec perl -pi -e "s#SITE_URL#https://$domain#g" {} +
echo "$domain" > "$out/CNAME"
# Without this file GitHub Pages runs Jekyll over the page.
touch "$out/.nojekyll"

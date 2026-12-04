#!/bin/zsh
# Publishes the site to the server: zsh website/deploy.sh
set -e
cd "$(dirname "$0")"
# The changelog pages are rebuilt from CHANGELOG.md and CHANGELOG_en.md each time.
python3 changelog.py
rsync -az --delete --exclude server --exclude deploy.sh --exclude changelog.py ./ root@120.26.52.95:/var/www/waytrace/
echo "Published to /var/www/waytrace"

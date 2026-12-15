#!/bin/bash
# Regenerates the Google Scholar citations plot (gscholar.R) once a day and
# publishes it to the `gscholar` branch of this repository. The home page
# loads it from:
#   https://raw.githubusercontent.com/hbahamonde/hbahamonde.github.io/gscholar/scholar_citations.png
#
# Run hourly by ~/Library/LaunchAgents/com.hectorbahamonde.gscholar.plist.
# It does real work only on the first successful run of each day; if Google
# Scholar or the network fails, the next hourly run retries.
# Log: ~/Library/Logs/gscholar-publish.log
# Run it by hand with:  bash gscholar_publish.sh --force

set -euo pipefail
export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"

REPO_URL="https://github.com/hbahamonde/hbahamonde.github.io.git"
BRANCH="gscholar"
FILE="scholar_citations.png"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WORK="$HOME/.gscholar-publish"
STAMP="$WORK/last_published"
TODAY="$(date +%Y-%m-%d)"

if [ "${1:-}" != "--force" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$TODAY" ]; then
  exit 0
fi

echo "== $(date '+%Y-%m-%d %H:%M:%S') updating Google Scholar plot"

# A private git directory used only for publishing, so the website checkout
# (and any work in progress there) is never touched.
mkdir -p "$WORK"
if [ ! -d "$WORK/repo.git" ]; then
  git init -q --bare "$WORK/repo.git"
fi
export GIT_DIR="$WORK/repo.git"

# 1. Make the figure.
rm -f "$WORK/$FILE"
GSCHOLAR_OUT="$WORK/$FILE" Rscript "$SCRIPT_DIR/gscholar.R"
if [ ! -s "$WORK/$FILE" ] || [ "$(wc -c < "$WORK/$FILE")" -lt 10000 ]; then
  echo "plot missing or too small; not publishing" >&2
  exit 1
fi

# 2. Publish it as the only file of a single fresh commit on the branch,
#    replacing the previous one, so the repository does not grow every day.
blob=$(git hash-object -w "$WORK/$FILE")
tree=$(printf '100644 blob %s\t%s\n' "$blob" "$FILE" | git mktree)
commit=$(git commit-tree "$tree" -m "Google Scholar citations, $TODAY")
git push -q --force "$REPO_URL" "$commit:refs/heads/$BRANCH"
git gc -q --prune=now

echo "$TODAY" > "$STAMP"
echo "published $commit"

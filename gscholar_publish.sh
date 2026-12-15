#!/bin/bash
# Regenerates the Google Scholar citations plot (gscholar.R) and the scholarly
# metrics (gscholar_metrics.R) once a day and publishes them to the `gscholar`
# branch of this repository. The home page loads them from:
#   https://raw.githubusercontent.com/hbahamonde/hbahamonde.github.io/gscholar/scholar_citations.png
#   https://raw.githubusercontent.com/hbahamonde/hbahamonde.github.io/gscholar/metrics.json
# metrics_history.csv on that branch keeps one row per source per day.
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

# 2. Update the metrics. If this fails (Scholar or OpenAlex down), the previous
#    metrics files are published again and the next hourly run retries.
RAW="https://raw.githubusercontent.com/hbahamonde/hbahamonde.github.io/$BRANCH"
if [ ! -s "$WORK/metrics_history.csv" ]; then
  curl -fsSL "$RAW/metrics_history.csv" -o "$WORK/metrics_history.csv" || rm -f "$WORK/metrics_history.csv"
fi
metrics_ok=1
if ! GSCHOLAR_DIR="$WORK" Rscript "$SCRIPT_DIR/gscholar_metrics.R"; then
  metrics_ok=0
  echo "metrics update failed; publishing the previous metrics" >&2
fi

# 3. Publish the files as a single fresh commit on the branch, replacing the
#    previous one, so the repository does not grow every day.
entries=""
for f in "$FILE" metrics.json metrics_history.csv; do
  [ -s "$WORK/$f" ] || continue
  blob=$(git hash-object -w "$WORK/$f")
  entries+="$(printf '100644 blob %s\t%s' "$blob" "$f")"$'\n'
done
tree=$(printf '%s' "$entries" | git mktree)
commit=$(git commit-tree "$tree" -m "Google Scholar citations and metrics, $TODAY")
git push -q --force "$REPO_URL" "$commit:refs/heads/$BRANCH"
git gc -q --prune=now

if [ "$metrics_ok" = 1 ]; then
  echo "$TODAY" > "$STAMP"
fi
echo "published $commit"

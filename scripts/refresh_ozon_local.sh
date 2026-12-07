#!/bin/bash
# Daily refresh of the Ozon support zones from this Mac.
#
# Why here and not in the GitHub workflow: Ozon blocks GitHub's servers by network address
# ("Похоже, нет соединения — выключите VPN"), while a home or office connection gets through.
# launchd runs this script (see scripts/install_ozon_schedule.sh); it works in its own copy of
# the repo under ~/.pvz-map-ozon so it never touches the folder a person is working in.
#
# What it does: downloads the zones, commits data/ozon_zones.geojson, and — only when the set
# of zones really changed — starts a map rebuild so the site catches up the same day.
# Safe to run several times a day: once today's zones are in, later runs do nothing.
set -u
export PATH="/opt/homebrew/opt/node@22/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

HOME_DIR="$HOME/.pvz-map-ozon"
REPO="$HOME_DIR/repo"
LOG="$HOME_DIR/refresh.log"
REMOTE="https://github.com/ivankorotaev777/map-.git"
mkdir -p "$HOME_DIR"
exec >>"$LOG" 2>&1
echo "=== $(date '+%Y-%m-%d %H:%M:%S') start"

# One run at a time (launchd can fire on wake while a manual run is going).
LOCK="$HOME_DIR/lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  # A lock older than two hours is a leftover from a crash, not a live run.
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +120 2>/dev/null)" ]; then rmdir "$LOCK"; mkdir "$LOCK" || exit 0
  else echo "another run is in progress — skipping"; exit 0; fi
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

[ -d "$REPO/.git" ] || git clone --quiet "$REMOTE" "$REPO" || { echo "clone failed"; exit 1; }
cd "$REPO" || exit 1
git fetch --quiet origin main && git reset --quiet --hard origin/main || { echo "no connection to GitHub — skipping"; exit 1; }

TODAY=$(date '+%Y-%m-%d')
zones_key() {   # the date-independent content of the file: which zones and what Ozon pays
  python3 -c "
import json, sys, hashlib
g = json.load(open('data/ozon_zones.geojson'))
rows = sorted((round(f['properties']['lat'], 4), round(f['properties']['lng'], 4),
               json.dumps(f['properties'].get('support'), sort_keys=True)) for f in g['features'])
print(g.get('fetched'), len(rows), hashlib.md5(json.dumps(rows).encode()).hexdigest())"
}
read -r OLD_DATE OLD_N OLD_HASH <<<"$(zones_key)"
# `touch ~/.pvz-map-ozon/force` makes the next run fetch even if today's zones are in (for testing).
FORCE=0; [ -e "$HOME_DIR/force" ] && { FORCE=1; rm -f "$HOME_DIR/force"; }
if [ "$OLD_DATE" = "$TODAY" ] && [ "$FORCE" = "0" ]; then echo "zones already refreshed today ($OLD_N) — nothing to do"; exit 0; fi

# Check up front that this job is allowed to publish — otherwise ten minutes of downloading
# would end in a refused push.
git push --dry-run --quiet origin HEAD:main || { echo "no permission to push to GitHub from this job — run 'gh auth login' and 'gh auth setup-git'"; exit 1; }

# Playwright lives next to the repo copy, not inside it, so the copy stays clean.
if [ ! -d "$HOME_DIR/node_modules/playwright" ]; then
  (cd "$HOME_DIR" && npm i --no-save --silent playwright) || { echo "npm install failed"; exit 1; }
fi
export NODE_PATH="$HOME_DIR/node_modules"

# The script itself keeps the old file when Ozon answers oddly (missing tiles, too few zones).
node scripts/fetch_ozon_zones.js >"$HOME_DIR/last_fetch.out" 2>&1; rc=$?
tr '\r' '\n' <"$HOME_DIR/last_fetch.out" | tail -2
[ "$rc" = "0" ] || { echo "fetch failed — old zones kept"; git checkout --quiet data/ozon_zones.geojson; exit 1; }

read -r NEW_DATE NEW_N NEW_HASH <<<"$(zones_key)"
if [ "$NEW_DATE" != "$TODAY" ]; then echo "file was not rewritten — old zones kept"; exit 1; fi
# A sudden collapse is more likely a half-answer from Ozon than a real change: leave it for a
# person to look at instead of wiping half the layer off the public map.
if [ "$NEW_N" -lt $((OLD_N / 2)) ]; then
  echo "zones dropped from $OLD_N to $NEW_N — suspicious, not publishing"; git checkout --quiet data/ozon_zones.geojson; exit 1
fi

git add data/ozon_zones.geojson
git -c user.name="ozon-refresh (Mac)" -c user.email="ozon-refresh@users.noreply.github.com" \
    commit --quiet -m "data(ozon): daily refresh — $NEW_N zones as of $TODAY (was $OLD_N)" || { echo "nothing to commit"; exit 0; }
pushed=0
for attempt in 1 2 3; do
  if git push --quiet origin HEAD:main; then pushed=1; break; fi
  git pull --quiet --rebase origin main || break
done
[ "$pushed" = "1" ] || { echo "push failed"; exit 1; }

if [ "$NEW_HASH" != "$OLD_HASH" ]; then
  echo "zones changed: $OLD_N → $NEW_N — starting a map rebuild"
  gh workflow run daily-update.yml --repo ivankorotaev777/map- || echo "could not start the rebuild; tomorrow's daily run will pick the zones up"
else
  echo "zones unchanged ($NEW_N) — date updated, the next daily run will show it"
fi
echo "=== $(date '+%Y-%m-%d %H:%M:%S') done"

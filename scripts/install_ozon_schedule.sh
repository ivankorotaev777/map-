#!/bin/bash
# Puts scripts/refresh_ozon_local.sh on this Mac's daily schedule (launchd).
#
#   bash scripts/install_ozon_schedule.sh            # install or update
#   bash scripts/install_ozon_schedule.sh --remove   # take it off the schedule
#
# The job runs at 10:00 and 16:00 and once after each login; the script itself does nothing
# if today's zones are already in, so the extra starts are only second chances for days when
# the Mac was asleep or offline in the morning. Log: ~/.pvz-map-ozon/refresh.log
set -eu
LABEL="uz.cifra.ozon-refresh"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
HOME_DIR="$HOME/.pvz-map-ozon"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "${1:-}" = "--remove" ]; then rm -f "$PLIST"; echo "Removed from the schedule."; exit 0; fi

mkdir -p "$HOME_DIR" "$HOME/Library/LaunchAgents"
# The job runs a copy kept outside the repo, so a half-edited working folder cannot break it.
cp "$(dirname "$0")/refresh_ozon_local.sh" "$HOME_DIR/refresh_ozon_local.sh"
chmod +x "$HOME_DIR/refresh_ozon_local.sh"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$HOME_DIR/refresh_ozon_local.sh</string></array>
  <key>StartCalendarInterval</key>
  <array>
    <dict><key>Hour</key><integer>10</integer><key>Minute</key><integer>0</integer></dict>
    <dict><key>Hour</key><integer>16</integer><key>Minute</key><integer>0</integer></dict>
  </array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$HOME_DIR/launchd.log</string>
  <key>StandardErrorPath</key><string>$HOME_DIR/launchd.log</string>
</dict>
</plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed: $LABEL — daily at 10:00 and 16:00. Log: $HOME_DIR/refresh.log"

#!/bin/zsh
# Re-signs and reinstalls LifeTracker on the iPad, resetting the 7-day clock.
# App data is preserved: installing over an existing app keeps its data container.
# Requires: iPad connected by USB-C and unlocked, Mac awake, Xcode signed in.

set -u
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
PROJ="/Users/apple/Documents/MY PROJECTS/LifeTracker"
UDID="00008101-000430192610801E"
DD="$HOME/Library/Developer/LifeTracker-refresh-dd"
LOG="$HOME/Library/Logs/lifetracker-refresh.log"
mkdir -p "$(dirname "$LOG")"

say_log() { print -r -- "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"; }

say_log "--- refresh start ---"

if ! xcrun devicectl list devices 2>/dev/null | grep -q "$UDID"; then
  say_log "iPad not connected - nothing done. Plug it in and rerun."
  osascript -e 'display notification "Plug in the iPad, then rerun." with title "LifeTracker refresh skipped"' 2>/dev/null
  exit 2
fi

cd "$PROJ" || { say_log "project folder missing"; exit 1; }

# Force Apple to issue a FRESH profile: drop the cached ones for this app first,
# otherwise Xcode reuses a still-valid profile and the 7-day clock does not move.
PD="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
if [ -d "$PD" ]; then
  find "$PD" -type f -name '*.mobileprovision' 2>/dev/null | while IFS= read -r f; do
    appid=$(security cms -D -i "$f" 2>/dev/null \
            | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null)
    case "$appid" in
      *com.pranavpande.LifeTracker*) rm -f "$f" && say_log "pruned stale profile $(basename "$f")" ;;
    esac
  done
fi


if ! xcodebuild -scheme LifeTracker -configuration Debug \
      -destination "id=$UDID" -allowProvisioningUpdates \
      -derivedDataPath "$DD" build >>"$LOG" 2>&1; then
  say_log "BUILD FAILED - see $LOG"
  osascript -e 'display notification "Build failed. Check the log." with title "LifeTracker refresh failed"' 2>/dev/null
  exit 1
fi

APP="$DD/Build/Products/Debug-iphoneos/LifeTracker.app"
if ! xcrun devicectl device install app --device "$UDID" "$APP" >>"$LOG" 2>&1; then
  say_log "INSTALL FAILED - is the iPad unlocked?"
  osascript -e 'display notification "Install failed. Unlock the iPad and rerun." with title "LifeTracker refresh failed"' 2>/dev/null
  exit 1
fi

PROF=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null)
EXP=$(printf '%s' "$PROF" | plutil -extract ExpirationDate raw -o - - 2>/dev/null)
CRE=$(printf '%s' "$PROF" | plutil -extract CreationDate raw -o - - 2>/dev/null)
say_log "profile issued $CRE"
say_log "OK - reinstalled. Profile now valid until ${EXP:-unknown}"
osascript -e "display notification \"Valid until ${EXP:-unknown}\" with title \"LifeTracker refreshed\"" 2>/dev/null

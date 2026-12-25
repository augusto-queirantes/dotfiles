#!/usr/bin/env bash
# Installs (or removes) the launchd user agent that runs bin/memory-guard: started
# at login, kept alive, run at low priority. Safe to run again: it rewrites the
# plist and reloads the agent.
#
#   install/memory-guard.sh [install]   write the plist and (re)load the agent
#   install/memory-guard.sh uninstall   unload the agent and remove the plist
#   install/memory-guard.sh status      is it loaded?
#
# MG_AGENTS_DIR and MG_NO_LOAD=1 let a test write the plist without touching
# launchd.
set -euo pipefail

LABEL=tech.augusto.memory-guard
AGENTS_DIR=${MG_AGENTS_DIR:-$HOME/Library/LaunchAgents}
PLIST=$AGENTS_DIR/$LABEL.plist
STATE_DIR=$HOME/.local/state/memory-guard
BIN=$HOME/.local/bin/memory-guard
DOMAIN=gui/$(id -u)

loaded() { launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }

case ${1:-install} in
  install)
    [[ -x $BIN ]] || {
      echo "$BIN is missing: run 'make bin' first." >&2
      exit 1
    }
    mkdir -p "$AGENTS_DIR" "$STATE_DIR"
    # launchd's PATH is /usr/bin:/bin:/usr/sbin:/sbin, which has everything the
    # guard uses (ps, top, footprint, lsof, python3, osascript).
    cat >"$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$BIN</string>
        <string>run</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>HOME</key>
        <string>$HOME</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>30</integer>
    <key>ProcessType</key>
    <string>Background</string>
    <key>LowPriorityIO</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/dev/null</string>
    <key>StandardErrorPath</key>
    <string>$STATE_DIR/launchd.err</string>
</dict>
</plist>
EOF
    plutil -lint "$PLIST" >/dev/null
    if [[ -n ${MG_NO_LOAD:-} ]]; then
      echo "wrote $PLIST"
      exit 0
    fi
    loaded && launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    launchctl bootstrap "$DOMAIN" "$PLIST"
    echo "memory-guard loaded ($LABEL). Check it with: memory-guard status"
    ;;
  uninstall)
    if [[ -z ${MG_NO_LOAD:-} ]] && loaded; then
      launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    fi
    rm -f "$PLIST"
    echo "memory-guard removed ($LABEL). Its log stays in $STATE_DIR."
    ;;
  status)
    if loaded; then echo "loaded: $LABEL"; else echo "not loaded: $LABEL"; fi
    ;;
  *)
    echo "usage: install/memory-guard.sh [install|uninstall|status]" >&2
    exit 2
    ;;
esac

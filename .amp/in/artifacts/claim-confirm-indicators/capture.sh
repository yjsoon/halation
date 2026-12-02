#!/usr/bin/env bash
# Captures the Ledger at desktop and card widths. Usage: capture.sh <web_url> <before|after>
set -euo pipefail
B="$1"; P="$2"; A="$(cd "$(dirname "$0")" && pwd)"
export AGENT_BROWSER_SESSION=claimfix
shot() {
  agent-browser set viewport "$1" 900 2 >/dev/null
  agent-browser open "$B/transactions?range=all&accounts=$2" >/dev/null
  agent-browser wait --text "Team Lunch" >/dev/null
  agent-browser eval "new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))" >/dev/null
  agent-browser screenshot "$A/$P-$3.png" | tail -1
  agent-browser eval "JSON.stringify({width: innerWidth, scrollWidth: document.documentElement.scrollWidth})"
}
shot 1440 all desktop-1440
magick "$A/$P-desktop-1440.png" -crop 2140x780+870+800 +repage "$A/$P-desktop-crop.png"
shot 900 all narrow-900
shot 390 all narrow-390
shot 390 acct-credit one-account-390

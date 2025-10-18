#!/bin/bash
#
# Packaging helper: install a curated set of webapps using the
# `omarchy-webapp-install` helper.
#
# Merge notes: adopt upstream's richer HEY invocation (includes a handler
# and mailto scheme) while preserving the script header and the rest
# of the existing webapp list.
#

set -euo pipefail

# Prefer an explicit OMARCHY_PATH if provided by the environment; keep a safe default.
OMARCHY_PATH="${OMARCHY_PATH:-$HOME/.local/share/omarchy}"

if ! command -v omarchy-webapp-install >/dev/null 2>&1; then
  echo "Error: omarchy-webapp-install is not available in PATH." >&2
  echo "Ensure you run this inside the Omarchy packaging environment or install the helper." >&2
  exit 1
fi

# HEY: use upstream's richer invocation to also register a mailto handler.
omarchy-webapp-install "HEY" "https://app.hey.com" "HEY.png" "omarchy-webapp-handler-hey %u" "x-scheme-handler/mailto"

# Classic/commonly used webapps
omarchy-webapp-install "Basecamp" "https://launchpad.37signals.com" "Basecamp.png"
omarchy-webapp-install "WhatsApp" "https://web.whatsapp.com/" "WhatsApp.png"
omarchy-webapp-install "Google Photos" "https://photos.google.com/" "Google Photos.png"
omarchy-webapp-install "Google Contacts" "https://contacts.google.com/" "Google Contacts.png"
omarchy-webapp-install "Google Messages" "https://messages.google.com/web/conversations" "Google Messages.png"

# Additional webapps
omarchy-webapp-install "ChatGPT" "https://chatgpt.com/" "ChatGPT.png"
omarchy-webapp-install "YouTube" "https://youtube.com/" "YouTube.png"
omarchy-webapp-install "GitHub" "https://github.com/" "GitHub.png"
omarchy-webapp-install "X" "https://x.com/" "X.png"
omarchy-webapp-install "Figma" "https://figma.com/" "Figma.png"
omarchy-webapp-install "Discord" "https://discord.com/channels/@me" "Discord.png"

# Zoom with explicit handler and scheme registration (upstream entry preserved)
omarchy-webapp-install "Zoom" "https://app.zoom.us/wc/home" "Zoom.png" "omarchy-webapp-handler-zoom %u" "x-scheme-handler/zoommtg;x-scheme-handler/zoomus"

# End of webapps list
exit 0

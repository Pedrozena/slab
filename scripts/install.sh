#!/bin/bash
# Builds Slab for this Mac and installs it, replacing the copy already installed.
#
#   scripts/install.sh                    installs to the Slab.app already installed, else /Applications
#                                         (or ~/Applications when /Applications isn't writable)
#   scripts/install.sh --app <path>       installs to this path
#
# Then it rebuilds the shortcuts with the new launcher (`Slab update`); shortcuts that are open are
# left as they are: quit them and run `Slab update` again. SLAB_SKIP_SHORTCUTS=1 skips this step.
set -euo pipefail

cd "$(dirname "$0")/.."

DEST=""
while [ $# -gt 0 ]; do
  case "$1" in
    --app) DEST="$2"; shift 2 ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
done

if [ -z "$DEST" ]; then
  for candidate in /Applications/Slab.app "$HOME/Applications/Slab.app"; do
    if [ -d "$candidate" ]; then DEST="$candidate"; break; fi
  done
fi
if [ -z "$DEST" ]; then
  if [ -w /Applications ]; then DEST=/Applications/Slab.app; else DEST="$HOME/Applications/Slab.app"; fi
fi

# Only this Mac's architecture: twice as fast as a universal build.
ARCHS="${ARCHS:-$(uname -m)}" scripts/build-app.sh

mkdir -p "$(dirname "$DEST")"
STAGING="$DEST.installing"
rm -rf "$STAGING"
ditto build/Slab.app "$STAGING"
rm -rf "$DEST"
mv "$STAGING" "$DEST"
echo "Installed $DEST"

if [ "${SLAB_SKIP_SHORTCUTS:-0}" = "1" ]; then exit 0; fi
echo "Updating shortcuts"
"$DEST/Contents/MacOS/Slab" update || echo "Some shortcuts were not updated. Quit them, then run: \"$DEST/Contents/MacOS/Slab\" update"

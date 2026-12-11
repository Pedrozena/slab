#!/bin/bash
# Checks whether the installed Slab matches main on GitHub and, if not, pulls main and installs it.
#
#   scripts/update.sh                 shows the changes, asks, then pulls and installs
#   scripts/update.sh --check         only shows the changes (exit 0: up to date, 10: update available)
#   scripts/update.sh --yes           doesn't ask
#   scripts/update.sh --app <path>    the installed Slab.app (default: /Applications, then ~/Applications)
#
# The checkout must be on main with no uncommitted changes, so a pull never disturbs your own work.
set -euo pipefail

cd "$(dirname "$0")/.."
export GIT_TERMINAL_PROMPT=0

CHECK_ONLY=0
ASSUME_YES=0
APP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK_ONLY=1; shift ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    --app) APP="$2"; shift 2 ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
done

if [ -z "$APP" ]; then
  for candidate in /Applications/Slab.app "$HOME/Applications/Slab.app"; do
    if [ -d "$candidate" ]; then APP="$candidate"; break; fi
  done
fi

INSTALLED=""
if [ -n "$APP" ] && [ -f "$APP/Contents/Info.plist" ]; then
  INSTALLED="$(/usr/libexec/PlistBuddy -c "Print :SlabCommit" "$APP/Contents/Info.plist" 2>/dev/null || true)"
fi

git fetch --quiet origin main
LATEST="$(git rev-parse origin/main)"

# What the installed Slab was built from; older builds didn't record it, so assume this checkout.
BASE="$INSTALLED"
if [ -z "$BASE" ] || ! git cat-file -e "$BASE^{commit}" 2>/dev/null; then
  BASE="$(git rev-parse HEAD)"
  echo "Installed: unknown (comparing with this checkout, $(git rev-parse --short HEAD))"
else
  echo "Installed: $(git rev-parse --short "$BASE")${APP:+ ($APP)}"
fi
echo "Latest:    $(git rev-parse --short "$LATEST") (main on GitHub)"

if [ -n "$INSTALLED" ] && [ "$INSTALLED" = "$LATEST" ]; then
  echo
  echo "Slab is up to date."
  exit 0
fi

CHANGES="$(git log --no-merges --format='- %s' "$BASE..$LATEST")"
echo
if [ -z "$CHANGES" ]; then
  if [ -n "$INSTALLED" ]; then
    echo "Your build has changes that aren't on main yet; nothing new to install."
    exit 0
  fi
  echo "No new changes on main. Your Slab doesn't record its version: reinstalling records it."
else
  echo "Changes:"
  echo "$CHANGES"
fi

# A pull is only safe on a clean main.
BLOCKER=""
BRANCH="$(git symbolic-ref --quiet --short HEAD || echo "")"
if [ "$BRANCH" != "main" ]; then
  BLOCKER="The checkout at $(pwd) is on ${BRANCH:-a detached HEAD}, not main. Switch to main to update."
elif [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  BLOCKER="The checkout at $(pwd) has uncommitted changes. Commit or stash them to update."
fi

if [ "$CHECK_ONLY" = "1" ]; then
  if [ -n "$BLOCKER" ]; then echo; echo "Note: $BLOCKER"; fi
  exit 10
fi
if [ -n "$BLOCKER" ]; then
  echo
  echo "$BLOCKER" >&2
  exit 1
fi

if [ "$ASSUME_YES" != "1" ]; then
  echo
  read -r -p "Pull main and install? [y/N] " answer
  case "$answer" in [yY]*) ;; *) echo "Not updated."; exit 0 ;; esac
fi

echo
git pull --ff-only --quiet origin main
scripts/install.sh ${APP:+--app "$APP"}

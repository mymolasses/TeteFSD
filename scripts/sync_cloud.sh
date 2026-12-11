#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ICLOUD_PROJECT_DIR="$HOME/Library/Mobile Documents/com~apple~CloudDocs/TeteFSD/TeteFSD-Project"
MSG="${1:-chore: sync TeteFSD project updates}"

cd "$REPO_DIR"

# Enforce GitHub commit author identity as mymolasses
git config user.name "mymolasses"
git config user.email "123858204+mymolasses@users.noreply.github.com"

if [[ -n "$(git status --porcelain)" ]]; then
  git add -A
  git commit -m "$MSG"
fi

if git remote get-url origin >/dev/null 2>&1; then
  echo "==> Pushing to GitHub origin ($(git remote get-url origin))..."
  git push -u origin main
fi

if git remote get-url vps >/dev/null 2>&1; then
  echo "==> Pushing backup to private remote..."
  git push vps main
fi

if [[ -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ]]; then
  echo "==> Mirroring local workspace (including local-only configs) to iCloud Drive..."
  mkdir -p "$ICLOUD_PROJECT_DIR"
  rsync -a --delete \
    --exclude 'ios/build/' \
    --exclude 'ios/.build/' \
    --exclude '*.ipa' \
    --exclude '.DS_Store' \
    "$REPO_DIR/" "$ICLOUD_PROJECT_DIR/"
  echo "==> iCloud sync complete: $ICLOUD_PROJECT_DIR"
fi

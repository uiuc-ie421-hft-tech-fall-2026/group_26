#!/bin/bash

# Get script location → repo root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

# Move to repo root
cd "$REPO_ROOT" || { echo "ERROR: could not cd into repo root"; exit 1; }

# Check for commit message
if [ -z "$1" ]; then
  echo "Usage: source git.sh \"commit message\""
  return 1 2>/dev/null || exit 1
fi

echo "===== Git Commit: $(date) ====="

git status
git add .

# Only commit if there are changes
if git diff --cached --quiet; then
  echo "No changes to commit."
else
  git commit -m "$1"
fi

echo "===== Done ====="
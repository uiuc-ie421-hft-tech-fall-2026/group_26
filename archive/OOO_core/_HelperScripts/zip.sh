#!/bin/bash

# Usage: source zip.sh <folder_name>

if [[ -z "$1" ]]; then
    echo "Usage: source zip.sh <folder_name>"
    return 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"

TARGET_FOLDER="$REPO_ROOT/$1"
ZIP_DIR="$REPO_ROOT/zips"

if [[ ! -d "$TARGET_FOLDER" ]]; then
    echo "ERROR: Folder '$1' not found in repo root"
    return 1
fi

mkdir -p "$ZIP_DIR"

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
FOLDER_NAME=$(basename "$1")
ZIP_PATH="$ZIP_DIR/${FOLDER_NAME}_${TIMESTAMP}.zip"

echo "Zipping $TARGET_FOLDER -> $ZIP_PATH"

cd "$REPO_ROOT" || return 1
zip -r "$ZIP_PATH" "$FOLDER_NAME" > /dev/null

echo "Done. Saved to $ZIP_PATH"
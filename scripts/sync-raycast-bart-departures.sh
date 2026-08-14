#!/usr/bin/env bash

set -euo pipefail

readonly UPSTREAM_URL="https://github.com/raycast/extensions.git"
readonly UPSTREAM_BRANCH="main"
readonly EXTENSION_PATH="extensions/bart-departures"
readonly BASE_BRANCH="${BASE_BRANCH:-main}"
readonly DEFAULT_SYNC_BRANCH="sync/raycast-bart-departures-$(date +%Y%m%d-%H%M%S)"

usage() {
  cat <<'EOF'
Usage: scripts/sync-raycast-bart-departures.sh [branch-name]

Copies the current Raycast Store source for BART Departures into this repository,
commits it on a new branch based on origin/main, pushes that branch, and opens a
pull request with GitHub CLI.

Set BASE_BRANCH to target a branch other than main.
EOF
}

fail() {
  echo "Error: $*" >&2
  exit 1
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

[[ "$#" -le 1 ]] || {
  usage >&2
  exit 1
}

for required_command in git gh tar mktemp; do
  command -v "$required_command" >/dev/null || fail "Required command not found: $required_command"
done

repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || fail "Run this script from inside raycast-bart."
cd "$repo_root"

starting_branch="$(git branch --show-current)"
[[ -n "$starting_branch" ]] || fail "Start from a named branch, not a detached HEAD."

[[ -z "$(git status --porcelain)" ]] || fail "Commit, stash, or discard your working-tree changes first."
git remote get-url origin >/dev/null || fail "This repository needs an origin remote."
gh auth status --hostname github.com >/dev/null || fail "Authenticate GitHub CLI with: gh auth login"

sync_branch="${1:-$DEFAULT_SYNC_BRANCH}"
git check-ref-format --branch "$sync_branch" >/dev/null || fail "Invalid branch name: $sync_branch"
git show-ref --verify --quiet "refs/heads/$sync_branch" && fail "Local branch already exists: $sync_branch"

echo "Fetching origin/$BASE_BRANCH..."
git fetch origin "$BASE_BRANCH"
base_ref="origin/$BASE_BRANCH"
git rev-parse --verify "$base_ref^{commit}" >/dev/null || fail "Missing base branch: $base_ref"

temporary_directory="$(mktemp -d "${TMPDIR:-/tmp}/raycast-bart-sync.XXXXXX")"
cleanup() {
  rm -rf "$temporary_directory"
}
trap cleanup EXIT

upstream_checkout="$temporary_directory/extensions"
echo "Fetching $EXTENSION_PATH from Raycast..."
git clone --depth=1 --filter=blob:none --sparse --branch "$UPSTREAM_BRANCH" "$UPSTREAM_URL" "$upstream_checkout"
git -C "$upstream_checkout" sparse-checkout set "$EXTENSION_PATH"

upstream_extension="$upstream_checkout/$EXTENSION_PATH"
[[ -f "$upstream_extension/package.json" ]] || fail "Raycast does not contain $EXTENSION_PATH on $UPSTREAM_BRANCH."

echo "Creating $sync_branch from $base_ref..."
git switch --create "$sync_branch" "$base_ref"

echo "Applying the current Raycast Store files..."
tar -C "$upstream_extension" -cf - . | tar -C "$repo_root" -xf -
git add --all

if git diff --cached --quiet; then
  git switch "$starting_branch"
  git branch --delete "$sync_branch"
  echo "raycast-bart is already in sync with Raycast."
  exit 0
fi

git commit -m "Sync BART Departures from Raycast Store"
git push --set-upstream origin "$sync_branch"

pull_request_url="$(gh pr create \
  --base "$BASE_BRANCH" \
  --head "$sync_branch" \
  --title "Sync BART Departures from Raycast Store" \
  --body "Syncs the current \`$EXTENSION_PATH\` files from the Raycast extensions repository.")"

echo "Created pull request: $pull_request_url"

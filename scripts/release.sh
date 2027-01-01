#!/usr/bin/env bash

# Usage: make release
#
# Merges origin/dev into main as "chore(release): <version>" and bumps lua/atlas/version.lua
#
# NOTE: Maybe switch to release-please ?

set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
	echo "You have uncommitted changes" >&2
	exit 1
fi

git fetch --tags origin

last=$(git describe --tags --abbrev=0 origin/main)
if ! [[ $last =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
	echo "Bad tag: $last" >&2
	exit 1
fi
major=${BASH_REMATCH[1]}
minor=${BASH_REMATCH[2]}
patch=${BASH_REMATCH[3]}

commits=$(git log --format='  %h %s' "$last..origin/dev")
if [ -z "$commits" ]; then
	echo "Nothing new since $last"
	exit 0
fi

subjects=$(git log --format=%s "$last..origin/dev")
bodies=$(git log --format=%b "$last..origin/dev")

# breaking -> minor, everything else -> patch (same as .releaserc.json)
if grep -qE '^[[:alnum:]_]+(\([^)]*\))?!:' <<<"$subjects" ||
	grep -qiE '^(\* +)?BREAKING[ -]CHANGE:' <<<"$bodies"; then
	next="$major.$((minor + 1)).0"
else
	next="$major.$minor.$((patch + 1))"
fi

echo "$last -> $next"
echo
echo "$commits"
echo
read -rp "Release $next? [y/N] " answer
[ "$answer" = y ] || exit 0

message="chore(release): $next"

git switch main
git merge --ff-only origin/main
git merge --no-ff --no-commit -m "$message" origin/dev
printf 'return "%s"\n' "$next" >lua/atlas/version.lua
git add lua/atlas/version.lua
git commit --no-edit

cat <<EOF

Created on main:

  $(git rev-parse --short HEAD) $message
  lua/atlas/version.lua: $next
EOF

echo
read -rp "Push main and update dev? [y/N] " answer
[ "$answer" = y ] || exit 0

git push origin main
git switch dev
git merge --ff-only main
git push origin dev

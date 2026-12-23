#!/usr/bin/env bash
set -e

LATEST_TAG=$(git describe --tags --abbrev=0 2>/dev/null || echo "v0.0.0")
CLEAN_VER="${LATEST_TAG#v}"

IFS='.' read -r MAJOR MINOR PATCH <<< "$CLEAN_VER"
MAJOR=${MAJOR:-0}
MINOR=${MINOR:-0}
PATCH=${PATCH:-0}

ARG="$1"

if [ -z "$ARG" ]; then
  # Alapértelmezett (minor): a középső számot emeli
  MINOR=$((MINOR + 1))
  PATCH=0
  NEW_VER="$MAJOR.$MINOR.$PATCH"
elif [ "$ARG" = "patch" ]; then
  # patch: az utolsó számot emeli
  PATCH=$((PATCH + 1))
  NEW_VER="$MAJOR.$MINOR.$PATCH"
elif [ "$ARG" = "major" ]; then
  # major: az első számot emeli
  MAJOR=$((MAJOR + 1))
  MINOR=0
  PATCH=0
  NEW_VER="$MAJOR.$MINOR.$PATCH"
else
  # Konkrét verzió (pl. 0.2.5 vagy v0.2.5)
  NEW_VER="${ARG#v}"
fi

NEW_TAG="v$NEW_VER"

echo "$NEW_TAG"

git tag -a "$NEW_TAG" -m "Release $NEW_TAG"
git push origin "$NEW_TAG"


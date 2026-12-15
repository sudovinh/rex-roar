#!/bin/sh
# Print the version that follows LAST for a BUMP of major, minor or patch.
#   next-version.sh 0.1.4 minor   ->  0.2.0
set -eu
[ $# -eq 2 ] || { echo "usage: next-version.sh LAST major|minor|patch" >&2; exit 2; }
case $1 in
  *[!0-9.]* | *.*.*.* | .* | *. | *..*) echo "not a version: $1" >&2; exit 2 ;;
  *.*.*) ;;
  *) echo "not a version: $1" >&2; exit 2 ;;
esac
IFS=. read -r major minor patch <<V
$1
V
case $2 in
  major) echo "$((major + 1)).0.0" ;;
  minor) echo "$major.$((minor + 1)).0" ;;
  patch) echo "$major.$minor.$((patch + 1))" ;;
  *) echo "not a bump: $2" >&2; exit 2 ;;
esac

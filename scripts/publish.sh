#!/bin/bash
# Releases a new version of Sidewheel through a pull request, so it works with a protected main:
#   1. Asks for the new version, raises the build number, then builds, notarises and installs it with build.sh. If that
#      fails, nothing is committed. The archive is kept with Xcode's own, as reading crash reports needs its symbols.
#   2. Commits the new version to a release branch, and opens a pull request that lists the changes since the last release.
#   3. Waits for the pull request's checks, and offers to merge it.
#   4. Tags the merged commit, and offers to publish it as a GitHub release. Its notes list the same changes,
#      with a link to compare the two versions.
#
# One-time setup: see ./scripts/build.sh --help. Then install the GitHub CLI and sign in:
#   brew install gh && gh auth login
#
# If origin is an SSH address, this uses the first key file that ssh has for github.com and that GitHub accepts. It uses
# the file itself rather than an SSH agent such as 1Password's, also to sign commits and tags if git is set to sign them.
# To use another key: GITHUB_SSH_KEY=~/.ssh/other ./scripts/publish.sh
#
# Usage:  ./scripts/publish.sh [--open] [--no-install]
#         ./scripts/publish.sh --finish
#   --open          launch the installed app afterwards (it is reopened anyway if it was running)
#   --no-install    leave /Applications alone
#   --finish        carry on with a release that stopped after it was built
# Run it on main, with nothing uncommitted or unpushed. (--finish builds nothing, so it allows uncommitted changes.)
set -euo pipefail
cd "$(dirname "$0")/.."
PBXPROJ=Sidewheel.xcodeproj/project.pbxproj
OUT=build/release
ARCHIVES="$HOME/Library/Developer/Xcode/Archives"
FINISH=0
BUILD_OPTIONS=()
for a in "$@"; do
  case "$a" in
    --open|--no-install) BUILD_OPTIONS+=("$a") ;;
    --finish) FINISH=1 ;;
    -h|--help) sed -n '2,/^set /p' scripts/publish.sh | sed '$d'; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
ask() { local reply; read -r -p "$1 [y/N] " reply || return 1; case "$reply" in [Yy]|[Yy][Ee][Ss]) ;; *) return 1 ;; esac; }
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$OUT/Sidewheel.app/Contents/Info.plist"; }
later() { echo "    to carry on later: ./scripts/publish.sh --finish"; }

# The names a release goes by
name_release() {
  TAG="v$VERSION"
  BRANCH="release/$TAG"
  ASSET="$OUT/Sidewheel-$VERSION.dmg"
  NOTES="$OUT/notes-$VERSION.md"
}

# Makes git use a key file for GitHub and for signing, only while this script runs
use_ssh_key() {
  local key command
  case "$(git remote get-url origin)" in git@*|ssh://*) ;; *) return 0 ;; esac
  while read -r key <&3; do
    key="${key/#\~/$HOME}"
    case "$key" in *.pub) continue ;; esac
    [ -f "$key" ] || continue
    command="ssh -i $(printf %q "$key") -o IdentitiesOnly=yes -o IdentityAgent=none"
    if GIT_SSH_COMMAND="$command" git ls-remote -q origin HEAD >/dev/null 2>&1; then
      echo "==> Using the SSH key $key"
      export GIT_SSH_COMMAND="$command"
      export GIT_CONFIG_COUNT=3
      export GIT_CONFIG_KEY_0=gpg.format GIT_CONFIG_VALUE_0=ssh
      export GIT_CONFIG_KEY_1=gpg.ssh.program GIT_CONFIG_VALUE_1=ssh-keygen
      export GIT_CONFIG_KEY_2=user.signingKey GIT_CONFIG_VALUE_2="$key"
      return 0
    fi
  done 3< <(if [ -n "${GITHUB_SSH_KEY:-}" ]; then echo "$GITHUB_SSH_KEY"; else ssh -G github.com | sed -n 's/^identityfile //p'; fi)
  [ -z "${GITHUB_SSH_KEY:-}" ] || die "GitHub didn't accept the key $GITHUB_SSH_KEY, or there is no such file"
  echo "==> No key file works for GitHub, so git uses its usual settings"
}

[ -t 0 ] || die "this asks questions, so run it in a terminal"
command -v gh >/dev/null || die "the GitHub CLI is missing: brew install gh && gh auth login"
gh auth status >/dev/null 2>&1 || die "the GitHub CLI isn't signed in: gh auth login"
[ "$(git symbolic-ref --short -q HEAD)" = main ] || die "releases are made from main"
[ "$FINISH" = 1 ] || [ -z "$(git status --porcelain)" ] || die "there are uncommitted changes; commit or stash them first"
use_ssh_key
git fetch -q --tags origin || die "could not fetch from origin"

# --- Steps 1 and 2: a new version, built and committed to a release branch -------------------------
# The one value a setting has in every configuration of the project.
setting() {
  local values
  values=$(sed -n "s/^[[:space:]]*$1 = \(.*\);\$/\1/p" "$PBXPROJ" | sort -u)
  [ "$(grep -c . <<<"$values")" = 1 ] || die "$1 is missing from the project, or differs between its configurations"
  echo "$values"
}

BUMPED=0
restore() {
  # The project had no other changes (checked above), so this only undoes the new version numbers.
  if [ "$BUMPED" = 1 ]; then
    git checkout -q HEAD -- "$PBXPROJ"
    # If the commit failed, the release branch is still empty
    if [ "$(git symbolic-ref --short -q HEAD)" = "${BRANCH:-}" ]; then git switch -q main && git branch -q -d "$BRANCH"; fi
    echo "The version numbers were put back; nothing was committed or pushed." >&2
  fi
}
trap restore EXIT

# Sets VERSION to the one to release
choose_version() {
  local current major minor patch keep='' reply
  current=$(setting MARKETING_VERSION)
  [[ "$current" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || die "MARKETING_VERSION is '$current', expected something like 1.0.0"
  major=$((10#${BASH_REMATCH[1]})) minor=$((10#${BASH_REMATCH[2]})) patch=$((10#${BASH_REMATCH[3]}))
  echo "Which version is this?"
  if ! git rev-parse -q --verify "refs/tags/v$current" >/dev/null; then
    keep=$current
    echo "  c  $keep (current, not released yet)"
  fi
  echo "  p  $major.$minor.$((patch + 1)) (patch: fixes)"
  echo "  m  $major.$((minor + 1)).0 (minor: new features)"
  echo "  j  $((major + 1)).0.0 (major)"
  while read -r -p "Choose ${keep:+c, }p, m or j: " reply; do
    case "$reply" in
      c) if [ -n "$keep" ]; then VERSION=$keep; return; fi ;;
      p) VERSION="$major.$minor.$((patch + 1))"; return ;;
      m) VERSION="$major.$((minor + 1)).0"; return ;;
      j) VERSION="$((major + 1)).0.0"; return ;;
    esac
  done
  die "no version chosen"
}

make_release() {
  local unfinished project built archive
  unfinished=$(git for-each-ref --format='%(refname:short)' refs/heads/release/ | head -n 1)
  [ -z "$unfinished" ] || die "$unfinished isn't finished. Carry on with it: ./scripts/publish.sh --finish
or give it up: gh pr close $unfinished; git push origin --delete $unfinished; git branch -D $unfinished"
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] ||
    die "main isn't the same as origin/main. Pull, or merge your unpushed commits through a pull request, then run this again."

  BUILD=$(setting CURRENT_PROJECT_VERSION)
  [[ "$BUILD" =~ ^[0-9]+$ ]] || die "CURRENT_PROJECT_VERSION is '$BUILD', expected a whole number"
  BUILD=$((10#$BUILD + 1))
  choose_version
  name_release
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then die "$VERSION is already released"; fi

  echo "==> Releasing $VERSION (build $BUILD)"
  BUMPED=1
  project=$(sed -e "s/^\([[:space:]]*MARKETING_VERSION = \).*;\$/\1$VERSION;/" \
                -e "s/^\([[:space:]]*CURRENT_PROJECT_VERSION = \).*;\$/\1$BUILD;/" "$PBXPROJ")
  printf '%s\n' "$project" > "$PBXPROJ"

  # (The odd expansion is for bash 3.2, where an empty array counts as unset.)
  ./scripts/build.sh ${BUILD_OPTIONS[@]+"${BUILD_OPTIONS[@]}"}
  built="$(plist CFBundleShortVersionString) (build $(plist CFBundleVersion))"
  [ "$built" = "$VERSION (build $BUILD)" ] || die "the app is version $built, expected $VERSION (build $BUILD)"
  cp "$OUT/Sidewheel.dmg" "$ASSET"

  [ -d "$OUT/Sidewheel.xcarchive/dSYMs/Sidewheel.app.dSYM" ] || die "the archive has no debug symbols"
  archive="$ARCHIVES/$(date +%Y-%m-%d)/Sidewheel $VERSION ($BUILD).xcarchive"
  echo "==> Keeping the archive: $archive"
  mkdir -p "$(dirname "$archive")"
  rm -rf "$archive"   # from an earlier attempt at the same release
  ditto "$OUT/Sidewheel.xcarchive" "$archive"

  echo "==> Committing to $BRANCH"
  git switch -q -c "$BRANCH"
  git commit -q -m "Release $VERSION" -- "$PBXPROJ"
  BUMPED=0
  git switch -q main
}

# --- Steps 2 to 4: from the pull request to the GitHub release -------------------------------------
# Each step is skipped if it's already done, so that --finish can carry on from anywhere.
pr() { gh pr view "$BRANCH" --json "$1" --jq "$2"; }

# The commits in a release, given the last of them on main: those after the release before
release_range() {
  local last
  if last=$(git describe --tags --abbrev=0 --match 'v*' "$1" 2>/dev/null); then echo "$last..$1"; else echo "$1"; fi
}

# What the release changes. Merged pull requests are one commit each on main, with their number in the title, which GitHub
# makes a link.
change_history() {
  local range
  range=$(release_range "$1")
  printf '## Changes since the last release\n'
  git log --first-parent --reverse --format='- %s' "$range"
}

pull_request_body() {
  printf 'Raises the version to %s.\n\n' "$VERSION"
  change_history "$(git merge-base origin/main "refs/heads/$BRANCH")"
}

release_notes() {
  local range url
  change_history "$TAG^"
  range=$(release_range "$TAG^")
  case "$range" in *..*)
    url=$(gh repo view --json url --jq .url) || return 1
    printf '\n**Full changelog:** %s\n' "$url/compare/${range%%..*}...$TAG" ;;
  esac
}

open_pull_request() {
  echo "==> Opening a pull request for $BRANCH"
  git push -q origin "refs/heads/$BRANCH:refs/heads/$BRANCH" || { later; die "the release branch could not be pushed"; }
  gh pr create --base main --head "$BRANCH" --title "Release $VERSION" --body "$(pull_request_body)" ||
    { later; die "the pull request could not be opened"; }
}

merge_pull_request() {
  local status
  echo "==> Waiting for the checks (this can take several minutes)"
  # They take a moment to appear. gh exits with 0 if they passed, 8 if they're still running.
  for _ in $(seq 1 24); do
    status=0
    gh pr checks "$BRANCH" >/dev/null 2>&1 || status=$?
    case "$status" in 0|8) break ;; esac
    sleep 5
  done
  gh pr checks "$BRANCH" --watch --fail-fast || { later; die "the checks haven't passed (see above). If the code needs a fix, give this release up:
  gh pr close $BRANCH; git push origin --delete $BRANCH; git branch -D $BRANCH"; }
  ask "Merge the pull request into main?" || { later; exit 0; }
  # Only the commit that was built, in case the branch has changed
  gh pr merge "$BRANCH" --squash --match-head-commit "$HEAD_COMMIT" --subject "Release $VERSION" --body "" ||
    { later; die "the pull request was not merged (see above)"; }
}

tag_release() {
  local state merged
  if ! state=$(pr state .state 2>/dev/null); then
    git rev-parse -q --verify "refs/heads/$BRANCH" >/dev/null || die "there is no release $VERSION to finish"
    open_pull_request
    state=OPEN
  elif [ "$state" = OPEN ]; then
    echo "==> Updating the pull request's description"
    gh pr edit "$BRANCH" --body "$(pull_request_body)" >/dev/null ||
      echo "warning: the description could not be updated (see above)" >&2
  fi
  HEAD_COMMIT=$(git rev-parse -q --verify "refs/heads/$BRANCH") || die "the branch $BRANCH is missing here"
  [ "$state" != CLOSED ] || die "the pull request for $BRANCH was closed without merging"
  if [ "$state" = OPEN ]; then merge_pull_request; fi

  merged=$(pr mergeCommit '.mergeCommit.oid // ""')
  [ -n "$merged" ] || { later; die "the pull request isn't merged yet"; }
  git fetch -q origin
  # The app was built from the release branch, so what was merged has to be the same
  git diff --quiet "$HEAD_COMMIT" "$merged" ||
    die "main has other changes that this build doesn't, so it wasn't tagged. Make a new release from main instead:
  git push origin --delete $BRANCH; git branch -D $BRANCH; git pull; ./scripts/publish.sh"

  echo "==> Tagging $TAG"
  git tag -a "$TAG" -m "Sidewheel $VERSION" "$merged"
}

finish_release() {
  if ! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then tag_release; fi
  git push -q origin "refs/tags/$TAG" || { later; die "the tag could not be pushed"; }

  # The branch has done its job. GitHub may have deleted its copy already.
  git push -q origin --delete "$BRANCH" 2>/dev/null || true
  git branch -q -D "$BRANCH" 2>/dev/null || true
  git merge -q --ff-only origin/main

  if gh release view "$TAG" >/dev/null 2>&1; then
    echo "==> $TAG is already published"
    return
  fi
  release_notes > "$NOTES" || { later; die "the release notes could not be written"; }
  printf '==> Release notes, which you can edit in %s before you answer:\n\n' "$NOTES"
  cat "$NOTES"
  echo
  if ask "Publish Sidewheel $VERSION on GitHub now?"; then
    gh release create "$TAG" "$ASSET" --verify-tag --title "Sidewheel $VERSION" --notes-file "$NOTES" ||
      { later; die "the release was not published (see above)"; }
    echo "==> Published $VERSION"
  else
    later
  fi
}

if [ "$FINISH" = 1 ]; then
  [ -d "$OUT/Sidewheel.app" ] || die "there is no build to finish releasing in $OUT"
  VERSION=$(plist CFBundleShortVersionString)
  name_release
  [ -f "$ASSET" ] || die "the build in $OUT wasn't made by this script"
  echo "==> Carrying on with $VERSION"
else
  make_release
fi
finish_release

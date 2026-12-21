#!/usr/bin/env bash
# release-workflow-test.sh — tests the shell of two steps of .github/workflows/release.yml without GitHub: the
# release guard ("Check the tag": tag = version, commit on main, the CI rule) and the publish step ("Publish the
# release"). Each case runs the step's `run:` block, taken from the workflow itself, in a throwaway git repository
# with a fake `gh` on the PATH that answers from files and logs every call.
#   bash scripts/release-workflow-test.sh
# Template only (the CI job that runs it sits in a "template only" block of ci.yml). The suite's release.sh runs the
# same CI rule and has its own cases for it (release-teste.sh, in dev-notes).
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
wf=${RELEASE_YML:-$here/.github/workflows/release.yml}
base=$(mktemp -d "${TMPDIR:-/tmp}/release-workflow-test.XXXXXX")
trap 'rm -rf "$base"' EXIT
fails=0
count=0

# step_run <step name>: the step's `run: |` block, dedented.
step_run() {
  awk -v name="$1" '
    !on && $0 ~ "^ *- name: " && substr($0, index($0, "- name: ") + 8) == name { on = 1; next }
    on == 1 && /^ *run: \|$/ { match($0, /^ */); key = RLENGTH; on = 2; next }
    on == 1 && /^ *- / { exit }
    on == 2 {
      if ($0 ~ /^ *$/) { print ""; next }
      match($0, /^ */)
      if (RLENGTH <= key) exit
      if (!ind) ind = RLENGTH
      print substr($0, ind + 1)
    }' "$wf"
}
guard_sh=$base/guard.sh
publish_sh=$base/publish.sh
step_run "Check the tag" >"$guard_sh"
step_run "Publish the release (a published file is never replaced)" >"$publish_sh"
[ -s "$guard_sh" ] && grep -q '^# >>> ci rule$' "$guard_sh" || { echo "FAIL: no guard step with the ci rule in $wf"; exit 1; }
[ -s "$publish_sh" ] || { echo "FAIL: no publish step in $wf"; exit 1; }

mkdir -p "$base/bin"
cat >"$base/bin/gh" <<'EOF'
#!/usr/bin/env bash
# Fake gh. $FAKE/runs: "sha status conclusion" lines; $FAKE/releases: what the releases query prints (or the word
# "fail"); every call goes to $FAKE/calls.
echo "$*" >>"$FAKE/calls"
case "$1 $2" in
  "run list")
    c=""; a=("$@")
    for ((i = 0; i < $#; i++)); do [ "${a[i]}" != -c ] || c=${a[i + 1]}; done
    l=$(awk -v c="$c" '$1 == c { print $2 " " $3; exit }' "$FAKE/runs" 2>/dev/null)
    echo "${l:-null null}" ;;
  "api --paginate")
    [ "$(cat "$FAKE/releases" 2>/dev/null)" != fail ] || exit 1
    cat "$FAKE/releases" 2>/dev/null ;;
  "release create" | "release upload" | "release edit") ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$base/bin/gh"

fail() { echo "  FAIL: $*"; ok=0; }
expect_rc() { [ "$rc" = "$1" ] || fail "exit $rc, expected $1"; }
expect_out() { grep -qF -- "$1" <<<"$out" || fail "output lacks: $1"; }
called() { grep -qF -- "$1" "$fake/calls" 2>/dev/null || fail "gh not called with: $1"; }
not_called() { ! grep -qF -- "$1" "$fake/calls" 2>/dev/null || fail "gh called with: $1"; }
case_() { # case_ <name> <function>
  count=$((count + 1)); ok=1
  sb=$base/$1; fake=$sb/fake; repo=$sb/repo
  mkdir -p "$fake"
  "$2"
  if [ $ok = 1 ]; then echo "ok    $1"; else echo "FAIL  $1"; sed 's/^/      | /' <<<"$out"; fails=$((fails + 1)); fi
}

# --- guard -------------------------------------------------------------------------------------------------------
IGNORE_ONE_LINE='name: CI
on:
  push:
    branches: [main, "claude/**"]
    paths-ignore: ["android/**", ".github/workflows/android-*.yml"]
  pull_request:
    paths-ignore: ["android/**"]
  workflow_dispatch:

jobs:
  check:
    runs-on: ubuntu-24.04
'
IGNORE_LIST='on:
  push:
    branches: [main]
    paths-ignore:
      - "android/**" # the app
      - .github/workflows/android-*.yml
  pull_request:
'
# A repository whose main has a Cargo.toml at 0.2.0 and the given ci.yml; origin/main = HEAD after `publish_main`.
new_repo() { # new_repo <ci.yml text>
  git init -q -b main "$repo"
  git -C "$repo" config user.name test && git -C "$repo" config user.email test@example.invalid
  git -C "$repo" config core.autocrlf false
  mkdir -p "$repo/.github/workflows"
  printf '%s' "$1" >"$repo/.github/workflows/ci.yml"
  printf '[package]\nname = "app"\nversion = "0.2.0"\n' >"$repo/Cargo.toml"
  echo code >"$repo/a.rs"
  git -C "$repo" add -A && git -C "$repo" commit -qm first
  git init -q --bare -b main "$sb/origin.git"
  git -C "$repo" remote add origin "$sb/origin.git"
}
commit() { # commit <path>...: one commit changing each path; prints nothing, sets $head
  local p
  for p in "$@"; do mkdir -p "$(dirname "$repo/$p")"; echo x >>"$repo/$p"; done
  git -C "$repo" add -A && git -C "$repo" commit -qm "change $*"
  head=$(git -C "$repo" rev-parse HEAD)
}
run_for() { echo "$(git -C "$repo" rev-parse "$1") $2" >>"$fake/runs"; }
guard() { # guard [tag]: the guard step on HEAD
  git -C "$repo" push -q origin HEAD:main && git -C "$repo" fetch -q origin
  out=$(cd "$repo" && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=tag GITHUB_REF_NAME="${1:-v0.2.0}" \
    GITHUB_REF=refs/tags/${1:-v0.2.0} GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REPOSITORY=org/app SKIP= GH_TOKEN=x \
    bash "$guard_sh" 2>&1)
  rc=$?
}

g_own_run_green() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; guard; expect_rc 0; expect_out "passed"; }
g_own_run_red() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed failure"; guard; expect_rc 1; expect_out "'completed failure'"; }
g_own_run_running() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "in_progress "; guard; expect_rc 1; expect_out "not completed success"; }
g_inherits_green() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; commit android/app/x.kt
  guard; expect_rc 0; expect_out "only touches what ci.yml ignores since"
}
g_inherits_list_form() {
  new_repo "$IGNORE_LIST"; run_for HEAD "completed success"; commit android/app/x.kt .github/workflows/android-ci.yml
  guard; expect_rc 0; expect_out "whose CI passed"
}
g_parent_red() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed failure"; commit android/app/x.kt
  guard; expect_rc 1; expect_out "'completed failure'"
}
g_middle_commit_code() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; commit b.rs; commit android/app/x.kt
  guard; expect_rc 1; expect_out "touches what ci.yml does not ignore"
}
g_code_no_run() { new_repo "$IGNORE_ONE_LINE"; commit b.rs; guard; expect_rc 1; expect_out "does not ignore"; }
g_cap() {
  local i
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"
  for i in 1 2 3 4 5 6; do commit "android/app/x$i.kt"; done
  guard; expect_rc 1; expect_out "nor for the 5 commits before it"
}
g_cap_edge() {
  local i
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"
  for i in 1 2 3 4 5; do commit "android/app/x$i.kt"; done
  guard; expect_rc 0
}
g_no_parent() { new_repo "$IGNORE_ONE_LINE"; guard; expect_rc 1; expect_out "has no parent"; }
g_no_paths_ignore() {
  new_repo $'on:\n  push:\n    branches: [main]\n'; run_for HEAD "completed success"; commit android/app/x.kt
  guard; expect_rc 1; expect_out "does not ignore"
}
g_negated() {
  new_repo $'on:\n  push:\n    paths-ignore: ["android/**", "!android/core/**"]\n'; run_for HEAD "completed success"
  commit android/core/lib.rs; guard; expect_rc 1; expect_out "does not ignore"
}
g_uncertain_plain() {
  # A plain pattern the rule cannot translate for sure matches nothing (the CI is kept), the others still count.
  new_repo $'on:\n  push:\n    paths-ignore: ["android/**", "src/{a,b}/**"]\n'; run_for HEAD "completed success"
  commit src/a/x.rs; guard; expect_rc 1; expect_out "does not ignore"
  commit android/app/x.kt; run_for HEAD~ "completed success"; guard; expect_rc 0
}
g_uncertain_negated() {
  # A negated one matches every path: nothing is ignored after it.
  new_repo $'on:\n  push:\n    paths-ignore: ["android/**", "!android/{a,b}/**"]\n'; run_for HEAD "completed success"
  commit android/app/x.kt; guard; expect_rc 1; expect_out "does not ignore"
}
g_unread_form() {
  new_repo $'on:\n  push: {paths-ignore: ["android/**"]}\n'; run_for HEAD "completed success"
  commit android/app/x.kt; guard; expect_rc 1
}
g_ignore_only_in_pr() {
  new_repo $'on:\n  pull_request:\n    paths-ignore: ["android/**"]\n  push:\n    branches: [main]\n'; run_for HEAD "completed success"
  commit android/app/x.kt; guard; expect_rc 1
}
g_merge_commit() {
  # A PR merged with a merge commit: the first parent is the main that had the run.
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"
  git -C "$repo" checkout -q -b fix && commit android/app/x.kt && git -C "$repo" checkout -q main
  git -C "$repo" merge -q --no-ff -m merge fix
  guard; expect_rc 0
}
g_tag_not_version() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; guard v0.3.0; expect_rc 1; expect_out "does not match"; }
g_not_on_main() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"
  git -C "$repo" push -q origin HEAD:main && commit b.rs && run_for HEAD "completed success"
  out=$(cd "$repo" && git fetch -q origin && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v0.2.0 \
    GITHUB_REF=refs/tags/v0.2.0 GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REPOSITORY=org/app SKIP= bash "$guard_sh" 2>&1)
  rc=$?; expect_rc 1; expect_out "is not on main"
}
g_branch_run() {
  out=$(env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=branch GITHUB_REF=refs/heads/x SKIP= bash "$guard_sh" 2>&1)
  rc=$?; expect_rc 0; expect_out "Not a tag"
}

# --- publish -----------------------------------------------------------------------------------------------------
ALL="local-app.msi,local-app.zip,local-app.AppImage,local-app.pkg.tar.zst,SHA256SUMS.txt"
publish() { # publish <what the releases query prints>
  mkdir -p "$sb/w/dist/windows" "$sb/w/dist/linux" "$sb/w/dist/arch"
  for f in windows/local-app.msi windows/local-app.zip linux/local-app.AppImage arch/local-app.pkg.tar.zst SHA256SUMS.txt; do
    echo data >"$sb/w/dist/$f"
  done
  [ "${EMPTY_OUTPUT:-}" != 1 ] || : >"$sb/w/dist/linux/local-app.AppImage"
  printf '%s' "$1" >"$fake/releases"
  out=$(cd "$sb/w" && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_NAME=v0.2.0 GITHUB_REPOSITORY=org/app GH_TOKEN=x \
    bash "$publish_sh" 2>&1)
  rc=$?
}
no_writes() { not_called "release create"; not_called "release upload"; not_called "release edit"; }

p_no_release() {
  publish ""; expect_rc 0
  called "release create v0.2.0 dist/windows/local-app.msi"; called "--verify-tag"; not_called "release upload"
}
p_draft_empty() {
  publish "true "$'\n'; expect_rc 0
  called "release upload v0.2.0 dist/windows/local-app.msi"; not_called "--clobber"; called "release edit v0.2.0 --draft=false"
}
p_draft_partial() {
  publish "true local-app.msi,local-app.zip"$'\n'; expect_rc 0; expect_out "never published"
  called "release upload v0.2.0 dist/windows/local-app.msi"; called "--clobber"; called "release edit v0.2.0 --draft=false"
}
p_draft_stray() { publish "true local-app.msi,old.exe"$'\n'; expect_rc 1; expect_out "old.exe"; no_writes; }
p_published_empty() {
  publish "false "$'\n'; expect_rc 0
  called "release upload v0.2.0 dist/windows/local-app.msi"; not_called "--clobber"; not_called "release edit"
}
p_published_partial() {
  publish "false local-app.msi,SHA256SUMS.txt"$'\n'; expect_rc 1
  expect_out "only part of its files (missing: local-app.AppImage local-app.pkg.tar.zst local-app.zip"; no_writes
}
p_published_complete() { publish "false $ALL"$'\n'; expect_rc 1; expect_out "already published with its files"; no_writes; }
p_two_releases() { publish "true "$'\n'"false $ALL"$'\n'; expect_rc 1; expect_out "more than one release"; no_writes; }
p_query_fails() { publish fail; expect_rc 1; no_writes; }
p_empty_output() { EMPTY_OUTPUT=1 publish ""; expect_rc 1; expect_out "missing or empty"; no_writes; }

for c in own_run_green own_run_red own_run_running inherits_green inherits_list_form parent_red middle_commit_code \
  code_no_run cap cap_edge no_parent no_paths_ignore negated uncertain_plain uncertain_negated unread_form ignore_only_in_pr \
  merge_commit tag_not_version not_on_main branch_run; do
  case_ "guard-${c//_/-}" "g_$c"
done
for c in no_release draft_empty draft_partial draft_stray published_empty published_partial published_complete \
  two_releases query_fails empty_output; do
  case_ "publish-${c//_/-}" "p_$c"
done
echo "--- $count cases, $fails failures"
[ $fails = 0 ]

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
# Fake gh; every call goes to $FAKE/calls.
#   run list: $FAKE/runs, "sha|status|conclusion|event|branch" lines, newest first; -c, -e and -b filter them (a run
#     of another event or branch never answers). The word "fail" in the file makes the call fail.
#   api .../commits/refs/tags/<tag>: $FAKE/tagsha (the commit the tag points to), or "fail".
#   api --paginate .../releases: $FAKE/releases (what the jq program prints), or "fail". The --jq program must read
#     the tag from env.tag (never spliced into the program); with jq on the PATH and $FAKE/releases.json, the
#     program itself runs on that JSON.
echo "$*" >>"$FAKE/calls"
a=("$@"); c=""; e=""; b=""; jq=""
for ((i = 0; i < $#; i++)); do
  case ${a[i]} in -c) c=${a[i + 1]} ;; -e) e=${a[i + 1]} ;; -b) b=${a[i + 1]} ;; --jq) jq=${a[i + 1]} ;; esac
done
case "$1 $2" in
  "run list")
    [ "$(cat "$FAKE/runs" 2>/dev/null)" != fail ] || exit 1
    l=$(awk -F'|' -v c="$c" -v e="$e" -v b="$b" '$1 == c && (e == "" || $4 == e) && (b == "" || $5 == b) { print $2 " " $3; exit }' "$FAKE/runs" 2>/dev/null)
    echo "${l:-null null}" ;;
  "api --paginate")
    if [[ $jq != *env.tag* || $jq == *"$tag"* ]]; then echo "fake gh: the jq program does not read env.tag: $jq" >&2; exit 1; fi
    [ "$(cat "$FAKE/releases" 2>/dev/null)" != fail ] || exit 1
    if command -v jq >/dev/null && [ -f "$FAKE/releases.json" ]; then jq -r "$jq" "$FAKE/releases.json"; else cat "$FAKE/releases" 2>/dev/null; fi ;;
  "api repos/"*)
    [[ $2 == */commits/refs/tags/* ]] || { echo "fake gh: unexpected api call: $*" >&2; exit 1; }
    t=$(cat "$FAKE/tagsha" 2>/dev/null); [ -n "$t" ] && [ "$t" != fail ] || exit 1
    echo "$t" ;;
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
run_for() { # run_for <rev> "<status> <conclusion>" [event] [branch]
  local st=${2% *}
  echo "$(git -C "$repo" rev-parse "$1")|$st|${2#"$st" }|${3:-push}|${4:-main}" >>"$fake/runs"
}
guard() { # guard [tag]: the guard step on HEAD (the tag points to HEAD, or to what $fake/tagsha.set says)
  git -C "$repo" push -q origin HEAD:main && git -C "$repo" fetch -q origin
  if [ -f "$fake/tagsha.set" ]; then cp "$fake/tagsha.set" "$fake/tagsha"; else git -C "$repo" rev-parse HEAD >"$fake/tagsha"; fi
  out=$(cd "$repo" && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=tag GITHUB_REF_NAME="${1:-v0.2.0}" \
    GITHUB_REF=refs/tags/${1:-v0.2.0} GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REPOSITORY=org/app SKIP= GH_TOKEN=x \
    bash "$guard_sh" 2>&1)
  rc=$?
}

g_own_run_green() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; guard; expect_rc 0; expect_out "passed"
  expect_out "ci-rule: ok $(git -C "$repo" rev-parse HEAD)"
}
g_own_run_other_event() {
  # Only a workflow_dispatch run (or a run of another branch) for the commit: not the CI of its push to main.
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success" workflow_dispatch; run_for HEAD "completed success" push claude/x
  guard; expect_rc 1; expect_out "has no parent"
}
g_parent_other_event() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success" workflow_dispatch; run_for HEAD "completed success" push claude/x
  commit android/app/x.kt; guard; expect_rc 1; expect_out "has no parent"
}
g_gh_fails() { new_repo "$IGNORE_ONE_LINE"; echo fail >"$fake/runs"; guard; expect_rc 1; expect_out "gh failed"; }
g_verdict_gh_status() {
  # ci_verdict signals a gh failure with 75 (release.sh retries only on it; bash uses 2 for a syntax error).
  new_repo "$IGNORE_ONE_LINE"; echo fail >"$fake/runs"
  out=$(cd "$repo" && sed -n '/^# >>> ci rule$/,/^# <<< ci rule$/p' "$guard_sh" >"$sb/rule.sh" && . "$sb/rule.sh" \
    && PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REPOSITORY=org/app ci_verdict "$(git rev-parse HEAD)" 2>&1)
  rc=$?; expect_rc 75
}
g_tag_moved() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; echo 0123456789abcdef0123456789abcdef01234567 >"$fake/tagsha.set"
  guard; expect_rc 1; expect_out "now points to 0123456789abcdef"
}
g_tag_unreadable() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; echo fail >"$fake/tagsha.set"; guard; expect_rc 1; expect_out "cannot read which commit"; }
g_ciyml_changed() {
  # The commit changes ci.yml itself (here, to ignore everything) along with code: it never counts as ignored.
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"
  printf 'on:\n  push:\n    paths-ignore: ["**"]\n' >"$repo/.github/workflows/ci.yml"; commit src/b.rs
  guard; expect_rc 1; expect_out "does not ignore"
}
g_empty_commit() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; git -C "$repo" commit -q --allow-empty -m empty
  guard; expect_rc 0; expect_out "whose CI passed"
}
g_reader_single_quotes() {
  new_repo $'on:\n  push:\n    paths-ignore: [\'android/**\', \'it\'\'s/**\']\n'; run_for HEAD "completed success"
  commit android/app/x.kt "it's/a"; guard; expect_rc 0
}
g_reader_bom_crlf() {
  new_repo $'\xef\xbb\xbfon:\r\n  push:\r\n    paths-ignore:\r\n      - "android/**" # the app\r\n'; run_for HEAD "completed success"
  commit android/app/x.kt; guard; expect_rc 0
}
g_reader_hash_in_quotes() {
  new_repo $'on:\n  push:\n    paths-ignore: ["a #b/**", "android/**"] # c\n'; run_for HEAD "completed success"
  commit "a #b/x" android/app/x.kt; guard; expect_rc 0
}
g_own_run_red() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed failure"; guard; expect_rc 1; expect_out "'completed failure'"; }
g_own_run_running() { new_repo "$IGNORE_ONE_LINE"; run_for HEAD "in_progress "; guard; expect_rc 1; expect_out "not completed success"; }
g_inherits_green() {
  new_repo "$IGNORE_ONE_LINE"; run_for HEAD "completed success"; commit android/app/x.kt
  guard; expect_rc 0; expect_out "only touches what ci.yml ignores since"; expect_out "ci-rule: ok $head"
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
  git -C "$repo" rev-parse HEAD >"$fake/tagsha"
  out=$(cd "$repo" && git fetch -q origin && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v0.2.0 \
    GITHUB_REF=refs/tags/v0.2.0 GITHUB_SHA="$(git rev-parse HEAD)" GITHUB_REPOSITORY=org/app SKIP= bash "$guard_sh" 2>&1)
  rc=$?; expect_rc 1; expect_out "is not on main"
}
g_branch_run() {
  out=$(env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_TYPE=branch GITHUB_REF=refs/heads/x SKIP= bash "$guard_sh" 2>&1)
  rc=$?; expect_rc 0; expect_out "Not a tag"
}

# --- publish -----------------------------------------------------------------------------------------------------
BUILT=1111111111111111111111111111111111111111
ALL="local-app.msi,local-app.zip,local-app.AppImage,local-app.pkg.tar.zst,SHA256SUMS.txt"
publish() { # publish <what the releases query prints>
  mkdir -p "$sb/w/dist/windows" "$sb/w/dist/linux" "$sb/w/dist/arch"
  for f in windows/local-app.msi windows/local-app.zip linux/local-app.AppImage arch/local-app.pkg.tar.zst SHA256SUMS.txt; do
    echo data >"$sb/w/dist/$f"
  done
  [ "${EMPTY_OUTPUT:-}" != 1 ] || : >"$sb/w/dist/linux/local-app.AppImage"
  printf '%s' "$1" >"$fake/releases"
  [ -f "$fake/tagsha" ] || echo "$BUILT" >"$fake/tagsha"
  out=$(cd "$sb/w" && env PATH="$base/bin:$PATH" FAKE="$fake" GITHUB_REF_NAME=v0.2.0 GITHUB_SHA="$BUILT" GITHUB_REPOSITORY=org/app GH_TOKEN=x \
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
  called "release upload v0.2.0 dist/windows/local-app.msi"; called "--clobber"; called "release edit v0.2.0 --draft=false --verify-tag"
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
p_tag_moved() { echo 2222222222222222222222222222222222222222 >"$fake/tagsha"; publish ""; expect_rc 1; expect_out "now points to 2222"; no_writes; }
p_tag_unreadable() { echo fail >"$fake/tagsha"; publish ""; expect_rc 1; expect_out "cannot read which commit"; no_writes; }
p_jq_program() {
  # The real jq program on real-shaped JSON (only where jq exists, as on the runner): picks this tag's draft only.
  if ! command -v jq >/dev/null; then
    [ -z "${GITHUB_ACTIONS:-}" ] || fail "no jq on the runner"
    out="skipped: no jq here (the runner has it)"; return
  fi
  printf '[{"tag_name":"v0.1.0","draft":false,"assets":[{"name":"old.msi"}]},{"tag_name":"v0.2.0","draft":true,"assets":[{"name":"local-app.msi"},{"name":"local-app.zip"}]},{"tag_name":"v0.2.00","draft":false,"assets":[]}]' >"$fake/releases.json"
  publish "unused"; expect_rc 0; expect_out "never published"; called "--clobber"
}
p_empty_output() { EMPTY_OUTPUT=1 publish ""; expect_rc 1; expect_out "missing or empty"; no_writes; }

for c in own_run_green own_run_other_event parent_other_event gh_fails verdict_gh_status tag_moved tag_unreadable ciyml_changed \
  empty_commit reader_single_quotes reader_bom_crlf reader_hash_in_quotes own_run_red own_run_running inherits_green inherits_list_form parent_red middle_commit_code \
  code_no_run cap cap_edge no_parent no_paths_ignore negated uncertain_plain uncertain_negated unread_form ignore_only_in_pr \
  merge_commit tag_not_version not_on_main branch_run; do
  case_ "guard-${c//_/-}" "g_$c"
done
for c in no_release draft_empty draft_partial draft_stray published_empty published_partial published_complete \
  two_releases query_fails empty_output tag_moved tag_unreadable jq_program; do
  case_ "publish-${c//_/-}" "p_$c"
done
echo "--- $count cases, $fails failures"
[ $fails = 0 ]

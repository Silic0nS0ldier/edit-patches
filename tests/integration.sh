#!/usr/bin/env bash

set -eu -o pipefail
shopt -s nullglob

REPO_DIR="$(rlocation "$TEST_WORKSPACE")"
ASPECT_CLI="$(rlocation "${1#../}")"
GIT="$(rlocation "${2#../}")"
ZIP="$(rlocation "${3#../}")"
PATH="$(dirname "$GIT"):$(dirname "$ZIP"):$PATH"
export PATH
if [[ "$(command -v git)" != "$GIT" ]]; then
  echo "FAIL: expected hermetic Git at $GIT, found $(command -v git)" >&2
  exit 1
fi
# The build for ARM64 Linux is from a modified source tree, which its version tells.
if [[ ! "$(git --version)" =~ ^git\ version\ 2\.56\.1(\.dirty)?$ ]]; then
  echo "FAIL: unexpected hermetic Git version: $(git --version)" >&2
  exit 1
fi
cd "$REPO_DIR"
TEST_DIR="${TEST_TMPDIR:-$(mktemp -d)}"
trap 'rm -rf -- "$TEST_DIR"' EXIT

export HOME="$TEST_DIR/home"
mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME="Test User"
export GIT_AUTHOR_EMAIL="test@example.com"
export GIT_AUTHOR_DATE="2026-01-01T00:00:00Z"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_COMMITTER_DATE="$GIT_AUTHOR_DATE"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_file_count() {
  local expected="$1"
  local directory="$2"
  local files=("$directory"/*.patch)
  [[ "${#files[@]}" -eq "$expected" ]] ||
    fail "expected $expected patch files in $directory, found ${#files[@]}"
}

assert_contains() {
  local pattern="$1"
  local file="$2"
  grep -q "$pattern" "$file" || fail "expected $file to contain $pattern"
}

git_repo="$TEST_DIR/repo"
remote="$TEST_DIR/remote.git"
patch_dir="$TEST_DIR/patches"
mkdir -p "$git_repo/pkg" "$patch_dir"
git init -q --bare --initial-branch=main "$remote"
git init -q --initial-branch=main "$git_repo"
git -C "$git_repo" config user.name "$GIT_AUTHOR_NAME"
git -C "$git_repo" config user.email "$GIT_AUTHOR_EMAIL"
git -C "$git_repo" remote add origin "$remote"
printf "base\n" >"$git_repo/pkg/file.txt"
git -C "$git_repo" add .
git -C "$git_repo" commit -qm base
git -C "$git_repo" push -qu origin main
git --git-dir="$remote" symbolic-ref HEAD refs/heads/main
base_commit="$(git -C "$git_repo" rev-parse HEAD)"

cat >"$TEST_DIR/edit-dirty.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
if [[ ! -e "$DIRTY_MARKER" ]]; then
  printf "edited\n" >>file.txt
  : >"$DIRTY_MARKER"
  exit 0
fi
git add file.txt
git commit -qm "edit package"
exit 0
EOF
chmod +x "$TEST_DIR/edit-dirty.sh"
export DIRTY_MARKER="$TEST_DIR/dirty-marker"

(
  cd "$REPO_DIR"
  SHELL="$TEST_DIR/edit-dirty.sh" \
    "$ASPECT_CLI" edit-patches git \
    --tui=false \
    --mode=shell \
    --patch-dir "$patch_dir" \
    --repo "$remote" \
    --ref "$base_commit" \
    --sub-dir pkg
)

assert_file_count 1 "$patch_dir"
patch_file=("$patch_dir"/*.patch)
assert_contains 'Subject: \[PATCH\] edit package' "${patch_file[0]}"
! grep -q '^diff --git a/pkg/' "${patch_file[0]}" ||
  fail "subdirectory export included the pkg/ prefix"

git -C "$git_repo" commit --allow-empty -qm "upstream update"
git -C "$git_repo" push -q origin main

cat >"$TEST_DIR/rebase.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
git rebase origin/main
exit 0
EOF
chmod +x "$TEST_DIR/rebase.sh"
SHELL="$TEST_DIR/rebase.sh" \
  "$ASPECT_CLI" edit-patches git \
  --tui=false \
  --mode=shell \
  --patch-dir "$patch_dir" \
  --repo "$remote" \
  --ref "$base_commit" \
  --sub-dir pkg

assert_file_count 1 "$patch_dir"
patch_file=("$patch_dir"/*.patch)
assert_contains 'Subject: \[PATCH\] edit package' "${patch_file[0]}"
! grep -q 'upstream update' "${patch_file[0]}" ||
  fail "export included the rebased upstream commit"

printf "upstream\n" >"$git_repo/pkg/file.txt"
git -C "$git_repo" add pkg/file.txt
git -C "$git_repo" commit -qm "conflicting upstream update"
git -C "$git_repo" push -q origin main
conflict_base="$(git -C "$git_repo" rev-parse HEAD)"

cat >"$TEST_DIR/resolve-conflict.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
if [[ ! -e "$CONFLICT_MARKER" ]]; then
  printf "upstream\nedited\n" >file.txt
  git add file.txt
  GIT_EDITOR=true git am --continue
  : >"$CONFLICT_MARKER"
fi
exit 0
EOF
chmod +x "$TEST_DIR/resolve-conflict.sh"
export CONFLICT_MARKER="$TEST_DIR/conflict-marker"
SHELL="$TEST_DIR/resolve-conflict.sh" \
  "$ASPECT_CLI" edit-patches git \
  --tui=false \
  --mode=shell \
  --patch-dir "$patch_dir" \
  --repo "$remote" \
  --ref "$conflict_base" \
  --sub-dir pkg
assert_file_count 1 "$patch_dir"
patch_file=("$patch_dir"/*.patch)
assert_contains 'Subject: \[PATCH\] edit package' "${patch_file[0]}"

patch_hash="$(git hash-object --no-filters "${patch_file[0]}")"
cat >"$TEST_DIR/cancel.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$TEST_DIR/cancel.sh"
set +e
(
  cd "$REPO_DIR"
  SHELL="$TEST_DIR/cancel.sh" \
    "$ASPECT_CLI" edit-patches git \
    --tui=false \
    --mode=shell \
    --patch-dir "$patch_dir" \
    --repo "$remote" \
    --ref "$conflict_base" \
    --sub-dir pkg
) >"$TEST_DIR/cancel.out" 2>&1
cancel_status=$?
set -e
[[ "$cancel_status" -ne 0 ]] || fail "cancellation returned success"
[[ "$patch_hash" == "$(git hash-object --no-filters "${patch_file[0]}")" ]] ||
  fail "cancellation changed the patch set"

conversion_repo="$TEST_DIR/conversion-repo"
conversion_patch_dir="$conversion_repo/patches"
mkdir -p "$conversion_patch_dir"
git init -q --initial-branch=main "$conversion_repo"
git -C "$conversion_repo" config user.name "$GIT_AUTHOR_NAME"
git -C "$conversion_repo" config user.email "$GIT_AUTHOR_EMAIL"
sed -n '/^diff --git /,$p' "${patch_file[0]}" >"$conversion_patch_dir/legacy.patch"
git -C "$conversion_repo" add patches/legacy.patch
git -C "$conversion_repo" commit -qm "legacy patch"
legacy_hash="$(git hash-object --no-filters "$conversion_patch_dir/legacy.patch")"
set +e
(
  cd "$REPO_DIR"
  SHELL="$TEST_DIR/cancel.sh" \
    "$ASPECT_CLI" edit-patches git \
    --tui=false \
    --mode=shell \
    --patch-dir "$conversion_patch_dir" \
    --repo "$remote" \
    --ref "$conflict_base" \
    --sub-dir pkg
) >"$TEST_DIR/conversion-cancel.out" 2>&1
conversion_status=$?
set -e
[[ "$conversion_status" -ne 0 ]] ||
  fail "legacy patch cancellation returned success"
[[ "$legacy_hash" == "$(git hash-object --no-filters "$conversion_patch_dir/legacy.patch")" ]] ||
  fail "cancellation changed a legacy patch during format conversion"

empty_patch_dir="$TEST_DIR/empty-patches"
mkdir "$empty_patch_dir"
cp "${patch_file[0]}" "$empty_patch_dir/"
cat >"$TEST_DIR/remove-patches.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
git reset --hard "$RESET_BASE"
exit 0
EOF
chmod +x "$TEST_DIR/remove-patches.sh"
RESET_BASE="$conflict_base" SHELL="$TEST_DIR/remove-patches.sh" \
  "$ASPECT_CLI" edit-patches git \
  --tui=false \
  --mode=shell \
  --patch-dir "$empty_patch_dir" \
  --repo "$remote" \
  --ref "$conflict_base" \
  --sub-dir pkg
assert_file_count 0 "$empty_patch_dir"

failed_cache_home="$TEST_DIR/failed-cache-home"
failed_patch_dir="$TEST_DIR/failed-patches"
mkdir -p "$failed_cache_home" "$failed_patch_dir"
set +e
HOME="$failed_cache_home" SHELL="$TEST_DIR/cancel.sh" \
  "$ASPECT_CLI" edit-patches git \
  --tui=false \
  --mode=shell \
  --patch-dir "$failed_patch_dir" \
  --repo "$TEST_DIR/missing-repository" \
  --ref "$base_commit" \
  >"$TEST_DIR/cache-failure.out" 2>&1
cache_status=$?
set -e
[[ "$cache_status" -ne 0 ]] || fail "repository cache failure returned success"
cache_files=("$failed_cache_home"/.cache/edit-patches/git-cache/*)
[[ "${#cache_files[@]}" -eq 0 ]] ||
  fail "repository cache failure left partial cache entries"

archive_root="$TEST_DIR/archive"
archive_dir="$archive_root/package"
mkdir -p "$archive_dir"
printf "archive\n" >"$archive_dir/archive.txt"
tar -C "$archive_root" -czf "$TEST_DIR/source.tar.gz" .
tar -C "$archive_root" -cJf "$TEST_DIR/source.tar.xz" .
(
  cd "$archive_root"
  zip -q -r "$TEST_DIR/source.whl" .
)

cat >"$TEST_DIR/edit-archive.sh" <<'EOF'
#!/usr/bin/env bash
set -eu
printf "edited\n" >>archive.txt
git add archive.txt
git commit -qm "edit archive"
exit 0
EOF
chmod +x "$TEST_DIR/edit-archive.sh"

for extension in tar.gz tar.xz whl; do
  archive_patch_dir="$TEST_DIR/archive-patches-$extension"
  mkdir "$archive_patch_dir"
  SHELL="$TEST_DIR/edit-archive.sh" \
    "$ASPECT_CLI" edit-patches archive \
    --tui=false \
    --mode=shell \
    --patch-dir "$archive_patch_dir" \
    --sub-dir package \
    --url "file://$TEST_DIR/source.$extension"
  assert_file_count 1 "$archive_patch_dir"
  archive_patch=("$archive_patch_dir"/*.patch)
  assert_contains 'Subject: \[PATCH\] edit archive' "${archive_patch[0]}"
done

archive_cancel_dir="$TEST_DIR/archive-cancel-patches"
mkdir "$archive_cancel_dir"
cp "${archive_patch[0]}" "$archive_cancel_dir/"
archive_cancel_patch=("$archive_cancel_dir"/*.patch)
archive_cancel_hash="$(git hash-object --no-filters "${archive_cancel_patch[0]}")"
set +e
SHELL="$TEST_DIR/cancel.sh" \
  "$ASPECT_CLI" edit-patches archive \
  --tui=false \
  --mode=shell \
  --patch-dir "$archive_cancel_dir" \
  --sub-dir package \
  --url "file://$TEST_DIR/source.tar.gz" \
  >"$TEST_DIR/archive-cancel.out" 2>&1
archive_cancel_status=$?
set -e
[[ "$archive_cancel_status" -ne 0 ]] ||
  fail "archive cancellation returned success"
[[ "$archive_cancel_hash" == "$(git hash-object --no-filters "${archive_cancel_patch[0]}")" ]] ||
  fail "archive cancellation changed the patch set"

missing_archive_home="$TEST_DIR/missing-archive-home"
missing_archive_patch_dir="$TEST_DIR/missing-archive-patches"
mkdir -p "$missing_archive_home" "$missing_archive_patch_dir"
set +e
HOME="$missing_archive_home" SHELL="$TEST_DIR/cancel.sh" \
  "$ASPECT_CLI" edit-patches archive \
  --tui=false \
  --mode=shell \
  --patch-dir "$missing_archive_patch_dir" \
  --url "file://$TEST_DIR/missing.tar.gz" \
  >"$TEST_DIR/archive-failure.out" 2>&1
archive_status=$?
set -e
[[ "$archive_status" -ne 0 ]] || fail "archive download failure returned success"
download_files=("$missing_archive_home"/.cache/edit-patches/archive-cache/*/*)
[[ "${#download_files[@]}" -eq 0 ]] ||
  fail "archive download failure left partial cache entries"

# --- Patch lists, freshness and non-interactive use ---

assert_same() {
  diff -u "$1" "$2" || fail "$2 has unexpected content"
}

# Runs the CLI in the workspace, expecting the given exit status.
expect_status() {
  local expected="$1"
  shift
  local status=0
  (cd "$workspace" && "$ASPECT_CLI" "$@" --tui=false) \
    >"$TEST_DIR/stdout" 2>"$TEST_DIR/stderr" </dev/null || status=$?
  if [[ "$status" -ne "$expected" ]]; then
    cat "$TEST_DIR/stdout" "$TEST_DIR/stderr" >&2
    fail "expected exit status $expected, got $status: $*"
  fi
}

# Edits a patch set by running a script in the worktree of a session.
edit_with() {
  local script="$1"
  shift
  expect_status 0 "$@" --mode=start
  (cd "$(sed -n 's/^worktree: //p' "$TEST_DIR/stdout")" && eval "$script") >/dev/null
  expect_status 0 edit-patches finish --session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
}

# Resolves conflicts in the worktree of a session in favor of the patches.
resolve_conflicts() {
  local worktree
  worktree="$(sed -n 's/^worktree: //p' "$TEST_DIR/stdout")"
  while [[ -n "$(git -C "$worktree" diff --name-only --diff-filter=U)" ]]; do
    assert_contains '^<<<<<<< ' "$worktree/file.txt"
    sed -i.bak '/^<<<<<<< /,/^=======$/d; /^>>>>>>> /d' "$worktree/file.txt" && rm "$worktree/file.txt.bak"
    git -C "$worktree" add file.txt
    git -C "$worktree" am --continue || true
  done
}

upstream="$TEST_DIR/upstream"
git init -q --initial-branch=main "$upstream"
mkdir "$upstream/pkg"
seq 1 30 >"$upstream/pkg/file.txt"
echo unrelated >"$upstream/unrelated.txt"
git -C "$upstream" config uploadpack.allowFilter true
git -C "$upstream" add .
git -C "$upstream" commit -qm base
git -C "$upstream" tag v1
seq 0 30 >"$upstream/pkg/file.txt"
git -C "$upstream" commit -qam "shift lines"
git -C "$upstream" tag v2
sed -i.bak 's/^10$/upstream/' "$upstream/pkg/file.txt" && rm "$upstream/pkg/file.txt.bak"
git -C "$upstream" commit -qam "conflict"
git -C "$upstream" tag v3

workspace="$TEST_DIR/workspace"
mkdir -p "$workspace/lib" "$workspace/third_party/foo"
cp -L "$REPO_DIR/MODULE.aspect" "$REPO_DIR"/*.axl "$workspace/"
cp -L "$REPO_DIR"/lib/*.axl "$workspace/lib/"
touch "$workspace/BUILD.bazel" "$workspace/third_party/foo/BUILD.bazel"
git init -q "$workspace"
edit_foo=(edit-patches git --patch-dir=third_party/foo --repo="$upstream" --sub-dir=pkg)
edit_line() {
  echo "sed -i.bak 's/^$1\$/$2/' file.txt && rm file.txt.bak && git commit -qam '$3'"
}

# A new patch set is added to the named rule, along with instructions.
cat >"$workspace/MODULE.bazel" <<EOF2
bazel_dep(name = "foo", version = "1")
git_override(
    module_name = "foo",
    remote = "$upstream",
    tag = "v1"  # pinned
)
EOF2
expect_status 1 "${edit_foo[@]}" --ref=v1 --rule=missing --mode=start
assert_contains 'Expected one rule named "missing"' "$TEST_DIR/stderr"
assert_file_count 0 "$workspace/third_party/foo"
edit_with "$(edit_line 10 ten 'Edit ten') && $(edit_line 20 twenty 'Edit twenty')" \
  "${edit_foo[@]}" --ref=v1 --rule=foo
cat >"$TEST_DIR/expected" <<EOF2
bazel_dep(name = "foo", version = "1")
git_override(
    module_name = "foo",
    remote = "$upstream",
    tag = "v1",  # pinned
    # To edit these patches, run from the workspace root:
    #   aspect edit-patches git --patch-dir=third_party/foo --repo=$upstream --ref=v1 --sub-dir=pkg --rule=foo
    patches = [
        "//third_party/foo:0001-Edit-ten.patch",
        "//third_party/foo:0002-Edit-twenty.patch",
    ],
    patch_strip = 1,
)
EOF2
assert_same "$TEST_DIR/expected" "$workspace/MODULE.bazel"
expect_status 0 edit-patches check
assert_contains 'FRESH foo (MODULE.bazel:8)$' "$TEST_DIR/stdout"

# Reordered, reworded, removed and added patches are reflected in every list
# without losing comments, unrelated entries, or the label style.
cat >"$workspace/MODULE.bazel" <<EOF2
git_override(
    module_name = "foo",
    remote = "$upstream",
    tag = "v1",
    # Agreed with upstream.
    # Edit: my-aspect edit-patches git --patch-dir=third_party/foo --repo=outdated --ref=v0
    patches = [  # keep in order
        "@other//:first.patch",
        # "quoted" comment about ten
        "//third_party/foo:0001-Edit-ten.patch",
        "//third_party/foo:0002-Edit-twenty.patch",  # about twenty
        # last
        "//third_party/bar:0002-Edit-twenty.patch",
    ],
)
other(name = "x", patches = ["//third_party/bar:only.patch"])
module(name = "ws")
include("//third_party:deps.MODULE.bazel")
EOF2
echo 'use_extension("@ws//:foo.bzl", "foo")' >"$workspace/third_party/deps.MODULE.bazel"
echo 'patches = ["//third_party/foo:0001-Edit-ten.patch"]' >"$workspace/unreachable.bzl"
cp "$workspace/unreachable.bzl" "$TEST_DIR/unreachable.bzl"
cat >"$workspace/foo.bzl" <<'EOF2'
'''patches = ["//third_party/foo:0001-Edit-ten.patch"]'''
def foo():
    repo(name = r"foo", patches = [Label("//third_party/foo:0001-Edit-ten.patch"), Label("//third_party/foo:0002-Edit-twenty.patch")])
EOF2
edit_with "
  git tag original && git reset -q --hard v1 &&
  git cherry-pick original && git commit -q --amend -m 'Reworded' &&
  $(edit_line 5 five 'Edit five') && git cherry-pick original~1" "${edit_foo[@]}" --ref=v1
cat >"$TEST_DIR/expected" <<EOF2
git_override(
    module_name = "foo",
    remote = "$upstream",
    tag = "v1",
    # Agreed with upstream.
    # Edit: my-aspect edit-patches git --patch-dir=third_party/foo --repo=$upstream --ref=v1 --sub-dir=pkg
    patches = [  # keep in order
        "@other//:first.patch",
        "//third_party/foo:0001-Reworded.patch",  # about twenty
        "//third_party/foo:0002-Edit-five.patch",
        # "quoted" comment about ten
        "//third_party/foo:0003-Edit-ten.patch",
        # last
        "//third_party/bar:0002-Edit-twenty.patch",
    ],
)
other(name = "x", patches = ["//third_party/bar:only.patch"])
module(name = "ws")
include("//third_party:deps.MODULE.bazel")
EOF2
assert_same "$TEST_DIR/expected" "$workspace/MODULE.bazel"
assert_same "$TEST_DIR/unreachable.bzl" "$workspace/unreachable.bzl"
cat >"$TEST_DIR/expected" <<EOF2
'''patches = ["//third_party/foo:0001-Edit-ten.patch"]'''
def foo():
    repo(name = r"foo",
        # To edit these patches, run from the workspace root:
        #   aspect edit-patches git --patch-dir=third_party/foo --repo=$upstream --ref=v1 --sub-dir=pkg
        patches = [
            Label("//third_party/foo:0001-Reworded.patch"),
            Label("//third_party/foo:0002-Edit-five.patch"),
            Label("//third_party/foo:0003-Edit-ten.patch"),
        ])
EOF2
assert_same "$TEST_DIR/expected" "$workspace/foo.bzl"

# Exporting again changes nothing.
cp -R "$workspace" "$TEST_DIR/before"
expect_status 0 "${edit_foo[@]}" --ref=v1 --mode=refresh
diff -r -x .git "$TEST_DIR/before" "$workspace" || fail "refreshing fresh patches changed the workspace"

# Checking what was checked before needs no network, nor does checking other
# patches to files of the same revision.
expect_status 0 edit-patches check
mv "$upstream" "$upstream.offline"
expect_status 0 edit-patches check
rm -r "$HOME/.cache/edit-patches/verified"
expect_status 0 edit-patches check
mv "$upstream.offline" "$upstream"
check_repos=("$HOME"/.cache/edit-patches/check-cache/*-upstream.git)
git --git-dir="${check_repos[0]}" rev-list --objects --missing=print --all >"$TEST_DIR/objects"
assert_contains "^?$(git -C "$upstream" rev-parse v1:unrelated.txt)" "$TEST_DIR/objects"
! grep -q "^?$(git -C "$upstream" rev-parse v1:pkg/file.txt)" "$TEST_DIR/objects" ||
  fail "the affected file was not fetched"
rm -r "$HOME/.cache/edit-patches/verified"

# Freshness does not depend on the Git configuration or identity.
cat >"$TEST_DIR/gitconfig" <<'EOF2'
[diff]
	algorithm = histogram
	context = 8
	noprefix = true
	mnemonicPrefix = true
	suppressBlankEmpty = true
[format]
	noprefix = true
	signOff = true
	suffix = .txt
	coverLetter = true
	subjectPrefix = CUSTOM
	attach = boundary
	thread = true
	headers = "X-Custom: yes\n"
	to = someone@example.com
	filenameMaxLength = 10
[user]
	useConfigOnly = true
EOF2
(
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig"
  expect_status 0 edit-patches check
)

# Lists out of step with the patch directory are stale.
sed -i.bak '/0002-Edit-five/d' "$workspace/foo.bzl"
expect_status 1 edit-patches check
assert_contains 'foo.bzl:6 does not list the patches' "$TEST_DIR/stdout"
expect_status 1 "${edit_foo[@]}" --ref=v1 --mode=refresh
assert_contains 'reference different patches' "$TEST_DIR/stderr"
mv "$workspace/foo.bzl.bak" "$workspace/foo.bzl"

# Lists which cannot be updated are rejected before any editing takes place.
cp "$workspace/MODULE.bazel" "$TEST_DIR/module"
sed -i.bak 's|^ *"//third_party/foo:0002.*|&"@other//:between.patch",|' "$workspace/MODULE.bazel"
expect_status 1 "${edit_foo[@]}" --ref=v1 --mode=start
assert_contains 'interleaves patches' "$TEST_DIR/stderr"
mv "$TEST_DIR/module" "$workspace/MODULE.bazel" && rm "$workspace/MODULE.bazel.bak"

# After a version bump the patches are checked against what the rule fetches.
sed -i.bak 's/tag = "v1"/tag = "v2"/' "$workspace/MODULE.bazel" && rm "$workspace/MODULE.bazel.bak"
rm "$workspace/foo.bzl"
expect_status 1 edit-patches check
assert_contains 'instructions use v1, but the rule fetches v2' "$TEST_DIR/stdout"
assert_contains '0003-Edit-ten.patch has drifted' "$TEST_DIR/stdout"
expect_status 0 "${edit_foo[@]}" --ref=v2 --mode=refresh
assert_contains '^@@ -8,7 +8,7 @@' "$workspace/third_party/foo/0003-Edit-ten.patch"
expect_status 0 edit-patches check

# Conflicts leave everything untouched unless a session is started.
rm -rf "$TEST_DIR/before"
cp -R "$workspace" "$TEST_DIR/before"
expect_status 1 "${edit_foo[@]}" --ref=v3 --mode=check
expect_status 3 "${edit_foo[@]}" --ref=v3 --mode=refresh
assert_contains 'do not apply to pkg/file.txt\. .*: aspect edit-patches git --patch-dir=third_party/foo .*--ref=v3 .*--mode=start$' \
  "$TEST_DIR/stderr"
sessions=("$HOME"/.cache/edit-patches/sessions/*)
[[ "${#sessions[@]}" -eq 0 ]] || fail "a session was left behind"
expect_status 3 "${edit_foo[@]}" --ref=v3 --mode=start
assert_contains '^status: conflict$' "$TEST_DIR/stdout"
session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
cp "$TEST_DIR/stdout" "$TEST_DIR/started"
expect_status 1 edit-patches finish --session="$session"
assert_contains 'in progress' "$TEST_DIR/stderr"
cp "$TEST_DIR/started" "$TEST_DIR/stdout"
diff -r -x .git "$TEST_DIR/before" "$workspace" || fail "conflicts changed the workspace"
resolve_conflicts
expect_status 0 edit-patches finish --session="$session"
[[ ! -e "$session" ]] || fail "finishing left the session behind"
assert_contains '^-upstream$' "$workspace/third_party/foo/0003-Edit-ten.patch"
assert_contains ' --ref=v3' "$workspace/MODULE.bazel"

# Without a terminal a session is started by default, with advice on how to continue.
# Sessions can be abandoned, and do not overwrite concurrent changes.
expect_status 0 "${edit_foo[@]}" --ref=v3
assert_contains 'as stdin is not a terminal' "$TEST_DIR/stderr"
assert_contains '^status: ready$' "$TEST_DIR/stdout"
session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
assert_contains "edit-patches finish --session=$session\$" "$TEST_DIR/stdout"
worktree="$(sed -n 's/^worktree: //p' "$TEST_DIR/stdout")"
echo uncommitted >>"$worktree/file.txt"
expect_status 1 edit-patches finish --session="$session"
assert_contains 'Commit or clean the changes' "$TEST_DIR/stderr"
git -C "$worktree" checkout -q .
echo >>"$workspace/third_party/foo/0001-Reworded.patch"
expect_status 1 edit-patches finish --session="$session"
assert_contains 'changed since the session started' "$TEST_DIR/stderr"
expect_status 0 edit-patches abort --session="$session"
[[ ! -e "$session" ]] || fail "aborting left the session behind"
expect_status 1 edit-patches abort --session="$workspace"
[[ -e "$workspace/MODULE.bazel" ]] || fail "aborting removed a directory which is not a session"

# Removing every patch keeps the list associated through its instructions.
rm "$workspace/third_party/foo"/*.patch
cp "$TEST_DIR/before/third_party/foo"/*.patch "$workspace/third_party/foo/"
edit_with 'git reset -q --hard v2' "${edit_foo[@]}" --ref=v2
assert_contains 'No patches are left' "$TEST_DIR/stderr"
assert_file_count 0 "$workspace/third_party/foo"
! grep -q '//third_party/foo:' "$workspace/MODULE.bazel" || fail "removed patches are still listed"
edit_with "$(edit_line 10 ten 'Edit ten')" "${edit_foo[@]}" --ref=v2
assert_contains '"//third_party/foo:0001-Edit-ten.patch"' "$workspace/MODULE.bazel"

# This includes where Git did not create the then empty directory.
cp "$workspace/MODULE.bazel" "$TEST_DIR/module"
mkdir "$workspace/patches"
cat >"$workspace/MODULE.bazel" <<EOF2
git_override(
    module_name = "foo",
    # aspect edit-patches git --patch-dir=patches/foo --repo=$upstream --ref=v1 --sub-dir=pkg
    patches = ["//:patches/foo/0001-Edit-ten.patch"],
    patch_strip = 1,
)
EOF2
expect_status 1 edit-patches check
assert_contains 'directory does not exist: patches/foo' "$TEST_DIR/stdout"
sed -i.bak 's/patches = .*/patches = [],/' "$workspace/MODULE.bazel"
expect_status 0 edit-patches check
edit_foo_removed=("${edit_foo[@]/third_party/patches}" --ref=v1)
expect_status 0 "${edit_foo_removed[@]}" --mode=refresh
edit_with "$(edit_line 10 ten 'Edit ten')" "${edit_foo_removed[@]}"
assert_contains '"//:patches/foo/0001-Edit-ten.patch"' "$workspace/MODULE.bazel"
edit_with 'git reset -q --hard HEAD~1' "${edit_foo_removed[@]}"
[[ ! -e "$workspace/patches/foo" ]] || fail "removing every patch left an empty directory behind"
expect_status 0 edit-patches upgrade --patch-dir=patches/foo --old-version=1 --version=2
assert_contains ' --ref=v2 ' "$workspace/MODULE.bazel"
rm -r "$workspace/patches"
mv "$TEST_DIR/module" "$workspace/MODULE.bazel"

# Credentials are not written to the instructions.
git config --file "$TEST_DIR/credentials" \
  "url.$upstream.insteadOf" https://user:secret@example.com/foo.git
(
  export GIT_CONFIG_GLOBAL="$TEST_DIR/credentials"
  expect_status 0 edit-patches git --patch-dir=third_party/foo --sub-dir=pkg --ref=v2 --mode=refresh \
    --repo=https://user:secret@example.com/foo.git
)
assert_contains ' --repo=https://example.com/foo.git ' "$workspace/MODULE.bazel"

# Archives are supported too.
mkdir "$workspace/third_party/bar"
cat >"$workspace/MODULE.bazel" <<EOF2
http_archive(
    name = "bar",
    urls = ["file://$TEST_DIR/source.tar.gz"],
    patches = [],
)
EOF2
edit_bar=(edit-patches archive --patch-dir=third_party/bar --sub-dir=package)
edit_with 'echo edited >>archive.txt && git commit -qam "Edit archive"' \
  "${edit_bar[@]}" --url="file://$TEST_DIR/source.tar.gz" --rule=bar
assert_contains 'patches = \["//:third_party/bar/0001-Edit-archive.patch"\],' "$workspace/MODULE.bazel"
assert_contains 'patch_args = \["-p1"\],' "$workspace/MODULE.bazel"
expect_status 0 edit-patches check --patch-dir=third_party/bar
cp "$TEST_DIR/source.tar.xz" "$TEST_DIR/bumped.tar.xz"
sed -i.bak 's/^\( *urls.*\)source.tar.gz/\1bumped.tar.xz/' "$workspace/MODULE.bazel" && rm "$workspace/MODULE.bazel.bak"
expect_status 1 edit-patches check
assert_contains 'the rule fetches .*bumped.tar.xz' "$TEST_DIR/stdout"

# --- Upgrades ---

# Releases of a module, the last of which conflicts with the first patch.
releases="$TEST_DIR/releases"
for version in 1.0.0 1.1.0 2.0.0; do
  mkdir -p "$releases/v$version/mod-$version"
  {
    [[ "$version" == 1.0.0 ]] || echo added
    seq 1 30
  } >"$releases/v$version/mod-$version/file.txt"
  [[ "$version" != 2.0.0 ]] || sed -i.bak 's/^10$/upstream/' "$releases/v$version/mod-$version/file.txt"
  rm -f "$releases/v$version/mod-$version/file.txt.bak"
  (cd "$releases/v$version" && zip -q -r "mod-v$version.zip" "mod-$version")
done
upgrade_dir="$workspace/patches/mod"
mkdir -p "$upgrade_dir/1.0.0"
cat >"$workspace/MODULE.bazel" <<'EOF2'
bazel_dep(name = "mod", version = "1.0.0")
bazel_dep(name = "other", version = "1.0.0")
single_version_override(
    module_name = "mod",
    patch_strip = 1,
    patches = [],
    version = "1.0.0",
)
EOF2
edit_with "$(edit_line 10 ten 'Edit ten') && $(edit_line 20 twenty 'Edit twenty')" \
  edit-patches archive --patch-dir=patches/mod/1.0.0 --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0

# File names someone chose are kept.
mv "$upgrade_dir/1.0.0/0001-Edit-ten.patch" "$upgrade_dir/1.0.0/0001_ten.patch"
mv "$upgrade_dir/1.0.0/0002-Edit-twenty.patch" "$upgrade_dir/1.0.0/0002_twenty.patch"
sed -i.bak 's/0001-Edit-ten/0001_ten/; s/0002-Edit-twenty/0002_twenty/' "$workspace/MODULE.bazel"
echo notes >"$upgrade_dir/1.0.0/README.md"
expect_status 0 edit-patches check

# Patches which still apply are moved along with everything which names the version.
expect_status 0 edit-patches upgrade --patch-dir=patches/mod/1.0.0 --version=1.1.0
cat >"$TEST_DIR/expected" <<EOF2
bazel_dep(name = "mod", version = "1.1.0")
bazel_dep(name = "other", version = "1.0.0")
single_version_override(
    module_name = "mod",
    patch_strip = 1,
    # To edit these patches, run from the workspace root:
    #   aspect edit-patches archive --patch-dir=patches/mod/1.1.0 --url=file://$releases/v1.1.0/mod-v1.1.0.zip --sub-dir=mod-1.1.0 --rule=mod
    patches = [
        "//:patches/mod/1.1.0/0001_ten.patch",
        "//:patches/mod/1.1.0/0002_twenty.patch",
    ],
    version = "1.1.0",
)
EOF2
assert_same "$TEST_DIR/expected" "$workspace/MODULE.bazel"
[[ ! -e "$upgrade_dir/1.0.0" ]] || fail "upgrading left the old directory behind"
[[ -e "$upgrade_dir/1.1.0/README.md" ]] || fail "upgrading lost a file which is not a patch"
assert_contains '^@@ -8,7 +8,7 @@' "$upgrade_dir/1.1.0/0001_ten.patch"
expect_status 0 edit-patches check

# A version which something else bumped is noticed. Conflicts are left to resolve.
sed -i.bak 's/"mod", version = "1.1.0"/"mod", version = "2.0.0"/; s/^    version = "1.1.0"/    version = "2.0.0"/' \
  "$workspace/MODULE.bazel"
expect_status 1 edit-patches check
assert_contains 'patches are for version 1.1.0, but 2.0.0 is used' "$TEST_DIR/stdout"
assert_contains 'edit-patches upgrade --patch-dir=patches/mod/1.1.0 --version=2.0.0$' "$TEST_DIR/stdout"
expect_status 3 edit-patches upgrade --patch-dir=patches/mod/1.1.0 --version=2.0.0
[[ -e "$upgrade_dir/1.1.0/0001_ten.patch" && ! -e "$upgrade_dir/2.0.0" ]] ||
  fail "patches were moved before conflicts were resolved"
session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
assert_contains '/mod-2.0.0/file.txt$' "$TEST_DIR/stdout"
resolve_conflicts
expect_status 0 edit-patches finish --session="$session"
assert_file_count 2 "$upgrade_dir/2.0.0"
assert_contains '^-upstream$' "$upgrade_dir/2.0.0/0001_ten.patch"
expect_status 0 edit-patches check

# The version may be in an included file which has nothing else of interest.
sed -i.bak '/^bazel_dep(name = "mod"/d; /^    version = /d' "$workspace/MODULE.bazel"
echo 'include("//:versions.MODULE.bazel")' >>"$workspace/MODULE.bazel"
echo 'bazel_dep(name = "mod", version = "1.1.0")' >"$workspace/versions.MODULE.bazel"
expect_status 1 edit-patches check
assert_contains 'patches are for version 2.0.0, but 1.1.0 is used' "$TEST_DIR/stdout"
rm "$workspace/versions.MODULE.bazel"

# Patches which only fail to apply for what surrounds their changes are merged. This takes
# files of the previous version, and ones in between patches, which are in neither archive.
# What the new version already has is dropped. None of this takes a Git identity.
rm -r "$upgrade_dir/2.0.0" && mkdir "$upgrade_dir/1.0.0"
cat >"$workspace/MODULE.bazel" <<'EOF2'
single_version_override(
    module_name = "mod",
    patches = [],
    version = "1.0.0",
)
EOF2
edit_with "$(edit_line 8 eight Close) && $(edit_line 10 upstream Upstreamed) &&
  { echo added && cat file.txt; } >new && mv new file.txt && $(edit_line 20 twenty Partly)" \
  edit-patches archive --patch-dir=patches/mod/1.0.0 --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
cp -R "$upgrade_dir/1.0.0" "$TEST_DIR/series"
(
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig"
  CI=true expect_status 0 edit-patches upgrade --patch-dir=patches/mod/1.0.0 --version=2.0.0
)
assert_contains '0002-Upstreamed.patch was dropped' "$TEST_DIR/stderr"
assert_contains 'some of the changes of 0003-Partly.patch' "$TEST_DIR/stderr"
! grep -qE '0001-Close.patch was|changes of 0001-Close' "$TEST_DIR/stderr" || fail "a patch which was kept is reported"
assert_contains '^+eight$' "$upgrade_dir/2.0.0/0001-Close.patch"
assert_contains '^ upstream$' "$upgrade_dir/2.0.0/0001-Close.patch"
assert_contains '^+twenty$' "$upgrade_dir/2.0.0/0002-Partly.patch"
! grep -q added "$upgrade_dir/2.0.0/0002-Partly.patch" || fail "a change of the new version is still in a patch"
expect_status 0 edit-patches check

# The previous version is also known from the edit command when given a new URL. Checks do
# not merge, as Bazel does not either.
rm -r "$upgrade_dir/2.0.0"
mv "$TEST_DIR/series" "$upgrade_dir/1.0.0"
sed -i.bak 's/2\.0\.0/1.0.0/g' "$workspace/MODULE.bazel"
sed -i.bak 's|^    patches = \[|&"//:patches/mod/1.0.0/0002-Upstreamed.patch",|; s|0002-Partly|0003-Partly|' "$workspace/MODULE.bazel"
new_url=(edit-patches archive --patch-dir=patches/mod/1.0.0 --rule=mod
  --url="file://$releases/v2.0.0/mod-v2.0.0.zip" --sub-dir=mod-2.0.0)
expect_status 1 "${new_url[@]}" --mode=check
assert_contains 'patches do not apply' "$TEST_DIR/stdout"
expect_status 0 "${new_url[@]}" --mode=refresh
assert_file_count 2 "$upgrade_dir/1.0.0"
rm -r "$upgrade_dir/1.0.0"

# A directory which is not named after a version tells nothing, even if the URL has its name.
cat >"$workspace/MODULE.bazel" <<'EOF2'
single_version_override(
    module_name = "mod",
    patches = [],
    version = "1.0.0",
)
EOF2
edit_with "$(edit_line 20 twenty 'Edit twenty')" \
  edit-patches archive --patch-dir=patches/releases --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
expect_status 0 edit-patches check
rm -r "$workspace/patches/releases"

# Everything which was bumped can be fixed at once, other than what conflicts.
mkdir -p "$workspace/patches/foo"
cat >"$workspace/MODULE.bazel" <<EOF2
git_override(
    module_name = "foo",
    remote = "$upstream",
    patches = [],
    tag = "v2",
)
single_version_override(
    module_name = "mod",
    patches = [],
    version = "1.0.0",
)
EOF2
edit_with "$(edit_line 10 ten 'Edit ten')" \
  edit-patches git --patch-dir=patches/foo --rule=foo --repo="$upstream" --ref=v2 --sub-dir=pkg
edit_with "$(edit_line 20 twenty 'Edit twenty')" \
  edit-patches archive --patch-dir=patches/mod/1.0.0 --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
sed -i.bak 's/tag = "v2"/tag = "v3"/; s/version = "1.0.0"/version = "1.1.0"/' "$workspace/MODULE.bazel"
expect_status 3 edit-patches check --fix
assert_contains 'CONFLICT foo ' "$TEST_DIR/stdout"
assert_contains ' --ref=v3 .*--mode=start$' "$TEST_DIR/stdout"
assert_contains 'FIXED mod ' "$TEST_DIR/stdout"
assert_contains ' --ref=v2 ' "$workspace/MODULE.bazel"
assert_contains '"//:patches/mod/1.1.0/0001-Edit-twenty.patch"' "$workspace/MODULE.bazel"
expect_status 0 edit-patches check --patch-dir=patches/mod/1.1.0
sed -i.bak 's/tag = "v3"/tag = "v2"/; s/version = "1.1.0"/version = "2.0.0"/' "$workspace/MODULE.bazel"
expect_status 0 edit-patches check --fix --output=json
[[ "$(head -c1 "$TEST_DIR/stdout")" == "{" ]] || fail "JSON output has something before it"
assert_contains '"status": "fixed"' "$TEST_DIR/stdout"
expect_status 0 edit-patches check
rm -r "$workspace/patches/foo" "$upgrade_dir/2.0.0"

# Checksums are updated, and packages move with their patches.
mkdir -p "$workspace/third_party/mod-1.0.0"
touch "$workspace/third_party/mod-1.0.0/BUILD.bazel"
cat >"$workspace/MODULE.bazel" <<EOF2
archive_override(
    module_name = "mod",
    integrity = "sha256-outdated",
    patches = [],
    strip_prefix = "mod-1.0.0",
    urls = ["file://$releases/v1.0.0/mod-v1.0.0.zip"],
)
bazel_dep(name = "mod", version = "1.0.0")
EOF2
edit_with "$(edit_line 20 twenty 'Edit twenty')" \
  edit-patches archive --patch-dir=third_party/mod-1.0.0 --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
assert_integrity() {
  local integrity
  integrity="$1-$(openssl dgst "-$1" -binary "$releases/v$2/mod-v$2.zip" | openssl base64 -A)"
  grep -qF "integrity = \"$integrity\"," "$workspace/MODULE.bazel" || fail "integrity was not updated"
}
# This includes those of rules whose URL was bumped already.
sed -i.bak '/urls = /s/1\.0\.0/1.1.0/g' "$workspace/MODULE.bazel"
expect_status 0 edit-patches upgrade --patch-dir=third_party/mod-1.0.0 --version=1.1.0
assert_integrity sha256 1.1.0
sed -i.bak 's/integrity = ".*"/integrity = "sha384-outdated"/' "$workspace/MODULE.bazel"
expect_status 0 edit-patches upgrade --patch-dir=third_party/mod-1.1.0 --version=2.0.0
assert_integrity sha384 2.0.0
assert_contains 'strip_prefix = "mod-2.0.0"' "$workspace/MODULE.bazel"
assert_contains '"//third_party/mod-2.0.0:0001-Edit-twenty.patch"' "$workspace/MODULE.bazel"

# Rules which fetch a commit are moved to that of the new version.
mkdir -p "$workspace/third_party/foo-1"
cat >"$workspace/MODULE.bazel" <<EOF2
git_override(
    module_name = "foo",
    remote = "file://$upstream",
    commit = "$(git -C "$upstream" rev-parse v1)",
)
bazel_dep(name = "foo", version = "1")
EOF2
edit_with "$(edit_line 20 twenty 'Edit twenty')" \
  edit-patches git --patch-dir=third_party/foo-1 --repo="file://$upstream" --ref=v1 --sub-dir=pkg --rule=foo
expect_status 0 edit-patches upgrade --patch-dir=third_party/foo-1 --version=2
assert_contains "commit = \"$(git -C "$upstream" rev-parse v2)\"" "$workspace/MODULE.bazel"
expect_status 0 edit-patches check

# Additional files in the edit command are updated too, even if these move with the patches.
echo 'OTHER_PATCHES = ["//:third_party/foo-2/0001-Edit-twenty.patch"]' >"$workspace/extra.bzl"
cp "$workspace/extra.bzl" "$workspace/third_party/foo-2/inner.bzl"
expect_status 0 edit-patches git --patch-dir=third_party/foo-2 --repo="file://$upstream" --ref=v2 --sub-dir=pkg \
  --bazel-file=extra.bzl --bazel-file=third_party/foo-2/inner.bzl --mode=refresh
expect_status 0 edit-patches upgrade --patch-dir=third_party/foo-2 --version=3
assert_contains '"//:third_party/foo-3/0001-Edit-twenty.patch"' "$workspace/extra.bzl"
assert_contains '"//:third_party/foo-3/0001-Edit-twenty.patch"' "$workspace/third_party/foo-3/inner.bzl"
assert_contains ' --ref=v3 .*--bazel-file=extra.bzl --bazel-file=third_party/foo-3/inner.bzl$' "$workspace/MODULE.bazel"
rm "$workspace/extra.bzl" "$workspace/third_party/foo-3/inner.bzl"

# The repository of the rule is what counts. That of the edit command may be a mirror of it,
# but not have another commit by the same name.
cp -R "$upstream" "$TEST_DIR/mirror"
cp -R "$upstream" "$TEST_DIR/fork"
git -C "$TEST_DIR/fork" tag -f v3 v1
sed -i.bak "s|remote = .*|remote = \"file://$TEST_DIR/mirror\",|; s|commit = .*|tag = \"v3\",|" "$workspace/MODULE.bazel"
sed -i.bak 's/ --bazel-file=.*//' "$workspace/MODULE.bazel"
expect_status 0 edit-patches check
sed -i.bak "s|remote = .*|remote = \"file://$TEST_DIR/fork\",|" "$workspace/MODULE.bazel"
expect_status 1 edit-patches check
assert_contains "instructions use file://$upstream, but the rule fetches from file://$TEST_DIR/fork\$" "$TEST_DIR/stdout"
assert_contains '0001-Edit-twenty.patch has drifted' "$TEST_DIR/stdout"
assert_contains " --repo=file://$TEST_DIR/fork --ref=v3 .*--mode=refresh\$" "$TEST_DIR/stdout"

# Archives have to match the checksum of the rule.
checksum="$(openssl dgst -sha256 -r "$releases/v1.0.0/mod-v1.0.0.zip" | cut -d' ' -f1)"
cat >"$workspace/MODULE.bazel" <<EOF2
http_archive(
    name = "mod",
    sha256 = "$checksum",
    url = "file://$releases/v1.0.0/mod-v1.0.0.zip",
)
EOF2
edit_with "$(edit_line 20 twenty 'Edit twenty')" \
  edit-patches archive --patch-dir=third_party/checksum --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
expect_status 0 edit-patches check
sed -i.bak 's/sha256 = ".*"/sha256 = "0123456789abcdef"/' "$workspace/MODULE.bazel"
expect_status 1 edit-patches check
assert_contains 'does not match the checksum' "$TEST_DIR/stdout"

# This includes those of rules whose patches were all removed.
edit_with 'git reset -q --hard HEAD~1' \
  edit-patches archive --patch-dir=third_party/checksum --rule=mod \
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip" --sub-dir=mod-1.0.0
assert_file_count 0 "$workspace/third_party/checksum"
expect_status 1 edit-patches check
assert_contains 'does not match the checksum' "$TEST_DIR/stdout"
sed -i.bak "s/sha256 = \".*\"/sha256 = \"$checksum\"/" "$workspace/MODULE.bazel"
expect_status 0 edit-patches check

# --- Nothing is lost ---

plain="$TEST_DIR/plain"
edit_plain=(edit-patches git --patch-dir="$plain" --repo="file://$upstream")
start() {
  expect_status 0 "$@" --mode=start
  session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
  worktree="$(sed -n 's/^worktree: //p' "$TEST_DIR/stdout")"
}
finish_rejects() {
  expect_status 1 edit-patches finish --session="$session"
  assert_contains "$1" "$TEST_DIR/stderr"
}

# The patch directory is created on export. Tags created while editing, and pushing the
# editing branch, do not make patches part of the source.
start "${edit_plain[@]}" --ref=v1
[[ ! -e "$plain" ]] || fail "the patch directory was created before exporting"
sed -i.bak 's/^10$/ten/' "$worktree/pkg/file.txt"
git -C "$worktree" commit -qam 'Edit ten'
git -C "$worktree" tag backup
sed -i.bak 's/^20$/twenty/' "$worktree/pkg/file.txt" && rm "$worktree/pkg/file.txt.bak"
git -C "$worktree" commit -qam 'Edit twenty'
git -C "$worktree" push -q origin edit-patches-branch
expect_status 0 edit-patches finish --session="$session"
git -C "$upstream" branch -q -D edit-patches-branch
assert_file_count 2 "$plain"

# Patches can be rebased onto any commit of any branch.
git -C "$upstream" checkout -q -b release/1.x v1
for name in one two; do
  echo "$name" >"$upstream/$name"
  git -C "$upstream" add .
  git -C "$upstream" commit -qm "Release $name"
done
git -C "$upstream" checkout -q main
start "${edit_plain[@]}" --ref=v1
git -C "$worktree" rebase -q origin/release/1.x~1
expect_status 0 edit-patches finish --session="$session"
assert_file_count 2 "$plain"
assert_contains "New base commit is $(git -C "$upstream" rev-parse release/1.x~1)" "$TEST_DIR/stderr"

# Branches other than the default, and commits of pull requests, can be edited.
expect_status 0 "${edit_plain[@]}" --ref=release/1.x --mode=refresh
git -C "$upstream" checkout -q --detach v1
git -C "$upstream" commit -q --allow-empty -m "Pull request"
pull_request="$(git -C "$upstream" rev-parse HEAD)"
git -C "$upstream" update-ref refs/pull/1/head HEAD
git -C "$upstream" checkout -q main
git -C "$upstream" config uploadpack.allowAnySHA1InWant true
for ref in "$pull_request" "$(tr a-f A-F <<<"$pull_request")" refs/pull/1/head; do
  expect_status 0 "${edit_plain[@]}" --ref="$ref" --mode=refresh
  assert_contains "New base commit is $pull_request" "$TEST_DIR/stderr"
done
expect_status 1 "${edit_plain[@]}" --ref=missing --mode=refresh
assert_contains 'missing is not a tag, branch or commit' "$TEST_DIR/stderr"
! grep -q Traceback "$TEST_DIR/stderr" || fail "a missing ref is not reported clearly"

# What patches cannot represent is rejected.
start "${edit_plain[@]}" --ref=v1
git -C "$worktree" checkout -q -b side HEAD~1
echo side >"$worktree/side"
git -C "$worktree" add side
git -C "$worktree" commit -qm side
git -C "$worktree" checkout -q edit-patches-branch
git -C "$worktree" merge -q -m "Merge side" side
finish_rejects 'Merge commits cannot be exported'
assert_file_count 2 "$plain"
expect_status 0 edit-patches abort --session="$session"

rm -r "$plain"
start "${edit_plain[@]}" --ref=v1 --sub-dir=./pkg/
echo outside >>"$worktree/../unrelated.txt"
git -C "$worktree" commit -qam "Only outside"
finish_rejects 'only change files outside of pkg'
echo inside >>"$worktree/file.txt"
git -C "$worktree" commit -qa --amend -m "Both"
echo ignored >"$worktree/ignored.log"
echo '*.log' >"$TEST_DIR/excludes"
git -C "$worktree" config core.excludesFile "$TEST_DIR/excludes"
expect_status 0 edit-patches finish --session="$session"
assert_contains 'WARNING: changes outside of pkg are not part of the patch for .* Both' "$TEST_DIR/stderr"
assert_contains 'Git ignores them: .*ignored.log' "$TEST_DIR/stderr"
assert_contains '^diff --git a/file.txt' "$plain/0001-Both.patch"

# Shells which are left with a rebase in progress, or another branch, are reopened.
rm -r "$plain"
cat >"$TEST_DIR/unfinished.sh" <<'EOF2'
#!/usr/bin/env bash
set -eu
if [[ ! -e "$STEPS" ]]; then
  echo one >>pkg/file.txt && git commit -qam one
  echo two >>pkg/file.txt && git commit -qam two
  GIT_SEQUENCE_EDITOR="sed -i.bak 1s/pick/edit/" git rebase -q -i HEAD~2
  git commit -q --amend -m reworded
  echo rebasing >"$STEPS"
elif grep -q rebasing "$STEPS"; then
  git rebase --continue
  git checkout -q --detach
  echo detached >"$STEPS"
else
  git checkout -q edit-patches-branch
fi
EOF2
chmod +x "$TEST_DIR/unfinished.sh"
STEPS="$TEST_DIR/steps" SHELL="$TEST_DIR/unfinished.sh" "$ASPECT_CLI" "${edit_plain[@]}" \
  --tui=false --mode=shell --ref=v1
[[ -e "$plain/0001-reworded.patch" && -e "$plain/0002-two.patch" ]] || fail "work in the shell was lost"

# Changes made in a shell can still be exported if that fails at first.
cat >"$TEST_DIR/latin.sh" <<'EOF2'
#!/usr/bin/env bash
printf 'caf\351\n' >latin.txt && git add latin.txt && git commit -qm latin
EOF2
chmod +x "$TEST_DIR/latin.sh"
status=0
SHELL="$TEST_DIR/latin.sh" "$ASPECT_CLI" "${edit_plain[@]}" \
  --tui=false --mode=shell --ref=v1 2>"$TEST_DIR/stderr" || status=$?
[[ "$status" -eq 1 ]] || fail "expected exporting an unsupported encoding to fail"
assert_contains 'not valid UTF-8. Patches in other encodings are not supported' "$TEST_DIR/stderr"
assert_file_count 2 "$plain"
session="$(sed -n 's/.*finish --session=//p' "$TEST_DIR/stderr")"
printf 'cafe\n' >"$session/worktree/latin.txt"
git -C "$session/worktree" commit -qa --amend --no-edit
expect_status 0 edit-patches finish --session="$session"
assert_file_count 3 "$plain"
[[ ! -e "$session" ]] || fail "finishing left the session behind"

printf '\351\n' >>"$plain/0003-latin.patch"
for mode in start refresh check; do
  expect_status 1 "${edit_plain[@]}" --ref=v1 --mode="$mode"
  assert_contains '0003-latin.patch is not valid UTF-8' "$TEST_DIR/stderr"
  ! grep -q Traceback "$TEST_DIR/stderr" || fail "unsupported encodings are not reported clearly"
done

cat >"$plain/0003-latin.patch" <<'EOF2'
From 0000000000000000000000000000000000000000 Mon Sep 17 00:00:00 2001
From: Test User <test@example.com>
Date: Thu, 1 Jan 2026 00:00:00 +0000
Subject: [PATCH] Add binary

diff --git a/bin.dat b/bin.dat
new file mode 100644
index 0000000..1234567
Binary files /dev/null and b/bin.dat differ
EOF2
for mode in start refresh check; do
  expect_status 1 "${edit_plain[@]}" --ref=v1 --mode="$mode"
  assert_contains '0003-latin.patch contains binary changes. Binary patches are not supported.' "$TEST_DIR/stderr"
  ! grep -q Traceback "$TEST_DIR/stderr" || fail "binary patches are not reported clearly"
done

# Line endings survive, whether of the source or of the patch. Symbolic links to
# patches are part of the patch set.
printf 'a\r\nb\r\n' >"$upstream/crlf.txt"
git -C "$upstream" -c core.autocrlf=false add crlf.txt
git -C "$upstream" commit -qm crlf
git -C "$upstream" tag crlf
rm -r "$plain"
start "${edit_plain[@]}" --ref=crlf
printf 'a\r\nc\r\n' >"$worktree/crlf.txt"
git -C "$worktree" commit -qam "Edit CRLF"
expect_status 0 edit-patches finish --session="$session"
expect_status 0 "${edit_plain[@]}" --ref=crlf --mode=check
rm -r "$plain" && mkdir "$plain"
edited_twenty="$workspace/third_party/foo-3/0001-Edit-twenty.patch"
awk '{ printf "%s\r\n", $0 }' "$edited_twenty" >"$TEST_DIR/windows.patch"
ln -s "$TEST_DIR/windows.patch" "$plain/0001-Edit-twenty.patch"
expect_status 0 "${edit_plain[@]}" --ref=v3 --sub-dir=pkg --mode=refresh
assert_same "$edited_twenty" "$plain/0001-Edit-twenty.patch"

# Line endings and modes do not depend on the Git configuration of who edits either.
mkdir "$TEST_DIR/endings"
echo '*.txt text' >"$TEST_DIR/endings/.gitattributes"
printf 'a\r\nb\r\n' >"$TEST_DIR/endings/file.txt"
tar -C "$TEST_DIR/endings" -cf "$TEST_DIR/endings.tar" .
echo '*.cmd text' >"$TEST_DIR/endings.gitattributes"
cat >"$TEST_DIR/endings.gitconfig" <<EOF2
[core]
	attributesFile = $TEST_DIR/endings.gitattributes
	autocrlf = true
	eol = crlf
	safecrlf = true
	filemode = false
EOF2
add_script="printf 'a\r\nb\r\n' >new.cmd && chmod +x new.cmd && git add new.cmd && git commit -qm 'Add script'"
edit_git=("${edit_plain[@]}" --ref=v1)
edit_archive=(edit-patches archive --patch-dir="$plain" --url="file://$TEST_DIR/endings.tar")
for edit in git archive; do
  edit_endings=("${edit_git[@]}")
  [[ "$edit" == git ]] || edit_endings=("${edit_archive[@]}")
  rm -r "$plain"
  (
    export GIT_CONFIG_GLOBAL="$TEST_DIR/endings.gitconfig"
    edit_with "$add_script" "${edit_endings[@]}"
    expect_status 0 "${edit_endings[@]}" --mode=check
  )
  assert_contains "^+a"$'\r'"\$" "$plain/0001-Add-script.patch"
  assert_contains '^new file mode 100755$' "$plain/0001-Add-script.patch"
  rm -r "$HOME/.cache/edit-patches/verified"
  expect_status 0 "${edit_endings[@]}" --mode=check
done

# Symbolic links in an archive cannot have anything outside of it edited.
git init -q "$TEST_DIR/outside"
git -C "$TEST_DIR/outside" commit -q --allow-empty -m "Not to be lost"
mkdir -p "$TEST_DIR/links/package"
touch "$TEST_DIR/links/package/file.txt"
ln -s "$TEST_DIR/outside" "$TEST_DIR/links/outside"
ln -s package "$TEST_DIR/links/inside"
tar -C "$TEST_DIR/links" -cf "$TEST_DIR/links.tar" .
edit_links=(edit-patches archive --patch-dir="$TEST_DIR/links-patches" --url="file://$TEST_DIR/links.tar" --mode=start)
expect_status 1 "${edit_links[@]}" --sub-dir=outside
assert_contains 'leads outside of the archive: outside' "$TEST_DIR/stderr"
[[ "$(git -C "$TEST_DIR/outside" log --format=%s)" == "Not to be lost" ]] || fail "a repository outside of the archive was changed"
expect_status 0 "${edit_links[@]}" --sub-dir=inside

# Archives are recognised without an extension.
cp "$TEST_DIR/source.tar.gz" "$TEST_DIR/v1.0"
cp "$releases/v1.0.0/mod-v1.0.0.zip" "$TEST_DIR/v2.0"
echo "not an archive" >"$TEST_DIR/v3.0"
edit_new=(edit-patches archive --patch-dir="$TEST_DIR/new" --mode=start)
expect_status 0 "${edit_new[@]}" --url="file://$TEST_DIR/v1.0" --sub-dir=package
expect_status 0 "${edit_new[@]}" --url="file://$TEST_DIR/v2.0" --sub-dir=mod-1.0.0
expect_status 1 "${edit_new[@]}" --url="file://$TEST_DIR/v3.0"
assert_contains 'may not be a supported archive' "$TEST_DIR/stderr"

# --- Patches for tools other than Bazel ---

# Several patch sets in one directory, in the plain format, with names a tool relies on.
flat="$TEST_DIR/flat"
mkdir -p "$flat/patches"
git init -q "$flat"
sed 's/^10$/ten/' "$releases/v1.0.0/mod-1.0.0/file.txt" >"$TEST_DIR/file.txt"
{
  echo "Explains why."
  echo
  diff -u --label a/file.txt --label b/file.txt "$releases/v1.0.0/mod-1.0.0/file.txt" "$TEST_DIR/file.txt" || true
} >"$flat/patches/mod@1.0.0.patch"
echo "unrelated" >"$flat/patches/@scope+other@3.0.0.patch"
git -C "$flat" add .
git -C "$flat" commit -qm patches
cp "$flat/patches/@scope+other@3.0.0.patch" "$TEST_DIR/unrelated.patch"
edit_flat=(edit-patches archive --patch-dir="$flat/patches" --sub-dir=mod-1.0.0
  --url="file://$releases/v1.0.0/mod-v1.0.0.zip")
edit_with "sed -i.bak 's/^20\$/twenty/' file.txt && rm file.txt.bak && git commit -qa --amend --no-edit" \
  "${edit_flat[@]}" --patch=mod@1.0.0.patch
! grep -qE 'INFO|WARNING' "$TEST_DIR/stderr" || fail "patches outside of a Bazel workspace caused noise"
assert_file_count 2 "$flat/patches"
assert_contains '^+twenty' "$flat/patches/mod@1.0.0.patch"
assert_contains '^Explains why.' "$flat/patches/mod@1.0.0.patch"
assert_same "$TEST_DIR/unrelated.patch" "$flat/patches/@scope+other@3.0.0.patch"
expect_status 0 "${edit_flat[@]}" --patch=mod@1.0.0.patch --mode=check
patch -s -p1 -d "$releases/v1.0.0/mod-1.0.0" <"$flat/patches/mod@1.0.0.patch"

# Only a number which is set apart from the subject is taken to be a prefix.
sed -n '/^--- /,$p' "$flat/patches/mod@1.0.0.patch" >"$flat/patches/3rd-party.patch"
git -C "$flat" add patches/3rd-party.patch
git -C "$flat" commit -qm "Third party"
expect_status 0 "${edit_flat[@]}" --patch=3rd-party.patch --mode=refresh
assert_contains '^Subject: \[PATCH\] 3rd party$' "$flat/patches/3rd-party.patch"
rm "$flat/patches/3rd-party.patch"

# A new patch takes the requested name.
edit_with "$(edit_line 5 five 'Edit five')" "${edit_flat[@]}" --patch=new@1.0.0.patch
assert_file_count 3 "$flat/patches"
assert_contains '^+five' "$flat/patches/new@1.0.0.patch"

# Without edit instructions the version to upgrade to is given along with the current source.
expect_status 2 "${edit_flat[@]}" --patch=mod@1.0.0.patch --upgrade-to=1.1.0 --mode=check
expect_status 2 "${edit_flat[@]}" --patch=mod@1.0.0.patch --upgrade-to=1.0.0
CI=true expect_status 0 "${edit_flat[@]}" --patch=mod@1.0.0.patch --upgrade-to=1.1.0
assert_contains 'mod@1.0.0.patch is now mod@1.1.0.patch' "$TEST_DIR/stderr"
[[ ! -e "$flat/patches/mod@1.0.0.patch" && -e "$flat/patches/new@1.0.0.patch" ]] ||
  fail "upgrading did not rename just the patch which was given"
patch -s -p1 -d "$releases/v1.1.0/mod-1.1.0" <"$flat/patches/mod@1.1.0.patch"

# The author of a plain patch is not taken from where the history of a shallow clone ends.
git clone -q --depth=1 "file://$flat" "$TEST_DIR/shallow"
edit_shallow=(edit-patches archive --patch-dir="$TEST_DIR/shallow/patches" --patch=mod@1.0.0.patch
  --sub-dir=mod-1.0.0 --url="file://$releases/v1.0.0/mod-v1.0.0.zip")
expect_status 1 "${edit_shallow[@]}" --mode=refresh
assert_contains 'git fetch --unshallow' "$TEST_DIR/stderr"
expect_status 1 "${edit_shallow[@]}" --mode=check
assert_contains 'not in the format Git exports' "$TEST_DIR/stdout"
git -C "$TEST_DIR/shallow" fetch -q --unshallow
expect_status 0 "${edit_shallow[@]}" --mode=refresh

# --- Partial clones and lost connections ---

# Only the files of the commit in question are fetched. The others are once they are needed,
# as is the one this patch was made from, which is only known by an abbreviated name.
large="$TEST_DIR/large"
cp -R "$upstream" "$large"
edit_large=(edit-patches git --patch-dir="$TEST_DIR/eight" --repo="file://$large" --sub-dir=pkg)
edit_with "$(edit_line 8 eight 'Edit eight')" "${edit_large[@]}" --ref=v2
cp -R "$TEST_DIR/eight" "$TEST_DIR/eight-v2"
rm -rf "$HOME/.cache/edit-patches/git-cache"
expect_status 0 "${edit_large[@]}" --ref=v3 --mode=refresh
assert_contains '^ upstream$' "$TEST_DIR/eight/0001-Edit-eight.patch"
clones=("$HOME"/.cache/edit-patches/git-cache/*-large.git)
GIT_NO_LAZY_FETCH=1 git --git-dir="${clones[0]}" cat-file -e v3:pkg/file.txt || fail "the files of the commit are not cached"
! GIT_NO_LAZY_FETCH=1 git --git-dir="${clones[0]}" cat-file -e v2:pkg/file.txt 2>/dev/null ||
  fail "files of other commits were fetched"

# Patches are left alone if only the names of files in them would be abbreviated differently.
blob="$(git -C "$large" rev-parse v3:pkg/file.txt)"
sed -i.bak "s/^index [0-9a-f]*/index $blob/" "$TEST_DIR/eight/0001-Edit-eight.patch"
rm "$TEST_DIR/eight/0001-Edit-eight.patch.bak"
cp "$TEST_DIR/eight/0001-Edit-eight.patch" "$TEST_DIR/expected"
expect_status 0 "${edit_large[@]}" --ref=v3 --mode=refresh
assert_same "$TEST_DIR/expected" "$TEST_DIR/eight/0001-Edit-eight.patch"

# Patches can be merged with another repository than the one they are for, even if these have
# no history in common.
moved="$TEST_DIR/moved"
git init -q --initial-branch=main "$moved"
git -C "$large" archive v3 | tar -x -C "$moved"
git -C "$moved" config uploadpack.allowFilter true
git -C "$moved" add .
git -C "$moved" commit -qm moved
git -C "$moved" tag v3
mkdir -p "$workspace/patches"
mv "$TEST_DIR/eight-v2" "$workspace/patches/eight"
cat >"$workspace/MODULE.bazel" <<EOF2
git_override(
    module_name = "foo",
    # aspect edit-patches git --patch-dir=patches/eight --repo=file://$large --ref=v2 --sub-dir=pkg
    patches = ["//:patches/eight/0001-Edit-eight.patch"],
    patch_strip = 1,
)
EOF2
expect_status 0 edit-patches git --patch-dir=patches/eight --repo="file://$moved" --ref=v3 --sub-dir=pkg --mode=refresh
assert_contains '^ upstream$' "$workspace/patches/eight/0001-Edit-eight.patch"
rm -r "$workspace/patches/eight"

# What fails for a connection which was lost is tried again, unlike what cannot succeed.
mkdir "$TEST_DIR/flaky"
cat >"$TEST_DIR/flaky/git" <<EOF2
#!/usr/bin/env bash
for command in clone diff checkout; do
  if [[ " \$* " == *" \$command "* && ! -e "$TEST_DIR/flaky/\$command" ]]; then
    touch "$TEST_DIR/flaky/\$command"
    exit 128
  fi
done
exec "$GIT" "\$@"
EOF2
chmod +x "$TEST_DIR/flaky/git"
rm -rf "$HOME/.cache/edit-patches/git-cache"
PATH="$TEST_DIR/flaky:$PATH" expect_status 0 "${edit_large[@]}" --ref=v3 --mode=refresh
[[ "$(grep -c 'Trying again' "$TEST_DIR/stderr")" -eq 3 ]] || fail "lost connections were not tried again"
expect_status 1 edit-patches git --patch-dir="$TEST_DIR/eight" --repo="file://$TEST_DIR/missing" --ref=v3 --mode=refresh
! grep -q 'Trying again' "$TEST_DIR/stderr" || fail "a repository which does not exist was tried again"

# --- Checks in CI ---

cat >"$workspace/MODULE.bazel" <<'EOF2'
other(name = "x", patches = ["//third_party/bar:only.patch"])
EOF2
rm -rf "$workspace/third_party/foo" && mkdir "$workspace/third_party/foo"
touch "$workspace/third_party/foo/BUILD.bazel"
printf 'git_override(\r\n  module_name = "foo",\r\n  patches = [\r\n    "@other//:first.patch",\r\n  ],\r\n)\r\n' \
  >>"$workspace/MODULE.bazel"

# The line endings and indentation of Bazel files are kept.
edit_with "$(edit_line 10 ten 'Edit ten')" "${edit_foo[@]}" --ref=v1 --rule=foo
{
  echo 'other(name = "x", patches = ["//third_party/bar:only.patch"])'
  printf '%s\r\n' 'git_override(' '  module_name = "foo",' \
    '  # To edit these patches, run from the workspace root:' \
    "  #   aspect edit-patches git --patch-dir=third_party/foo --repo=$upstream --ref=v1 --sub-dir=pkg --rule=foo" \
    '  patches = [' '    "@other//:first.patch",' '    "//third_party/foo:0001-Edit-ten.patch",' '  ],' ')'
} >"$TEST_DIR/expected"
assert_same "$TEST_DIR/expected" "$workspace/MODULE.bazel"

# Lists which cannot be checked only fail strict checks.
expect_status 0 edit-patches check
assert_contains 'SKIPPED x (MODULE.bazel:1) has no edit instructions' "$TEST_DIR/stdout"
expect_status 1 edit-patches check --strict

# Files which cannot be read are pointed out, as lists in them are not checked.
cp "$workspace/MODULE.bazel" "$TEST_DIR/module"
echo 'include("//:latin.MODULE.bazel")' >>"$workspace/MODULE.bazel"
printf '# caf\351\n' >"$workspace/latin.MODULE.bazel"
expect_status 0 edit-patches check
assert_contains 'WARNING: ignoring any patch lists in latin.MODULE.bazel' "$TEST_DIR/stderr"
rm "$workspace/latin.MODULE.bazel"
mv "$TEST_DIR/module" "$workspace/MODULE.bazel"

# Results can be read by other programs, and annotate pull requests.
sed -i.bak 's/^-10$/-11/' "$workspace/third_party/foo/0001-Edit-ten.patch"
(
  export GITHUB_ACTIONS=true GITHUB_WORKSPACE="$workspace"
  expect_status 1 edit-patches check
)
cat "$TEST_DIR/stdout" "$TEST_DIR/stderr" >"$TEST_DIR/output"
assert_contains '^::error file=MODULE.bazel,line=6' "$TEST_DIR/output"
expect_status 1 edit-patches check --output=json
[[ "$(head -c1 "$TEST_DIR/stdout")" == "{" ]] || fail "JSON output has something before it"
assert_contains '"status": "stale"' "$TEST_DIR/stdout"
assert_contains '"ok": false' "$TEST_DIR/stdout"
assert_contains '"patch_dir": "third_party/foo"' "$TEST_DIR/stdout"
grep -qF '"names":["foo"]' <<<"$(tr -d ' \n' <"$TEST_DIR/stdout")" || fail "JSON output lacks the name of the rule"

# Nobody would continue a session in CI, unless an agent runs there.
CI=true expect_status 1 "${edit_foo[@]}" --ref=v1
assert_contains 'STALE' "$TEST_DIR/stdout"
CI=true expect_status 1 edit-patches git --patch-dir=third_party/none --repo="$upstream" --ref=v1
CI=true AI_AGENT=test expect_status 3 "${edit_foo[@]}" --ref=v1
assert_contains '^status: conflict' "$TEST_DIR/stdout"
session="$(sed -n 's/^session: //p' "$TEST_DIR/stdout")"
mv "$workspace/third_party/foo/0001-Edit-ten.patch.bak" "$workspace/third_party/foo/0001-Edit-ten.patch"

# Invalid arguments are told apart from other failures.
expect_status 2 "${edit_foo[@]}" --ref=v1 --patch=name
expect_status 2 edit-patches git --patch-dir=third_party/foo --repo="$upstream" --ref=v1 --sub-dir=../pkg
! grep -q Traceback "$TEST_DIR/stderr" || fail "an invalid argument is not reported clearly"

# Sessions of other versions can only be discarded.
sed -i.bak 's/"format": *[0-9]*/"format":0/' "$session/session.json"
expect_status 1 edit-patches finish --session="$session"
assert_contains 'another version of edit-patches' "$TEST_DIR/stderr"

# Cleaning keeps what was used recently, and sessions unless asked to discard them.
cache="$HOME/.cache/edit-patches"
expect_status 0 edit-patches clean
[[ -e "${check_repos[0]}" ]] || fail "a cache which is in use was removed"
expect_status 0 edit-patches clean --max-age-days=0 --dry-run
[[ -e "${check_repos[0]}" ]] || fail "a dry run removed something"
expect_status 0 edit-patches clean --max-age-days=0
assert_contains "Kept session $session" "$TEST_DIR/stdout"
[[ -e "$session" && ! -e "${check_repos[0]}" ]] || fail "cleaning did not remove just the caches"
git -C "$session/worktree" rev-list --all --objects >/dev/null ||
  fail "cleaning broke a kept session by removing its alternates cache"
expect_status 0 edit-patches clean --max-age-days=0 --sessions
[[ ! -e "$session" ]] || fail "cleaning did not discard the session"
remains="$(find "$cache" -mindepth 2)"
[[ -z "$remains" ]] || fail "cleaning left something behind: $remains"

# The location of caches and what the CLI is called can be configured.
mkdir "$workspace/.aspect"
cat >"$workspace/.aspect/config.axl" <<EOF2
load("settings.axl", "EditPatchesSettings")

def config(ctx: ConfigContext):
    ctx.traits[EditPatchesSettings].program = "tools/aspect"
    ctx.traits[EditPatchesSettings].cache_dir = "$TEST_DIR/caches"
    ctx.tasks["edit-patches/check"].args.strict = True
EOF2
expect_status 1 edit-patches check
assert_contains 'FRESH foo (MODULE.bazel:6)' "$TEST_DIR/stdout"
[[ -d "$TEST_DIR/caches/check-cache" && -z "$(find "$cache" -mindepth 2)" ]] || fail "the configured cache was not used"
sed -i.bak '/edit-patches git/d' "$workspace/MODULE.bazel"
expect_status 0 "${edit_foo[@]}" --ref=v1 --mode=refresh
assert_contains '#   tools/aspect edit-patches git' "$workspace/MODULE.bazel"

# Tasks which run at the same time share caches without damaging them.
rm -rf "$TEST_DIR/caches"
pids=()
for i in 1 2 3 4; do
  (cd "$workspace" && "$ASPECT_CLI" "${edit_foo[@]}" --ref=v1 --mode=start --tui=false) >"$TEST_DIR/run$i" 2>&1 </dev/null &
  pids+=("$!")
done
for pid in "${pids[@]}"; do
  wait "$pid" || {
    cat "$TEST_DIR"/run? >&2
    fail "tasks which run at the same time interfere"
  }
done
[[ "$(find "$TEST_DIR/caches/git-cache" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ]] || fail "the clone cache has leftovers"

echo "Integration tests passed"

# Checking

Patches keep applying as the source drifts, until line offsets and context are so
outdated that the next edit rewrites far more than intended.
[`edit-patches check`](commands.md#edit-patches-check) finds these.

It checks every patch list with an [edit command](patch-lists.md#edit-commands) above it,
using the repository and revision, or URL, the rule fetches when these are written
literally, so a version bump which leaves patches or edit commands behind is caught. For
modules from a registry, this requires that the patch directory is named after the version.
An edit command may use a mirror, so long as it has the same commit. The check fails if:

- re-exporting would change a patch
- patches do not apply
- an archive does not match the checksum of the rule
- a list does not match its directory

Patches are not merged, unlike when [upgrading](upgrading.md#conflicts), as Bazel does not
do so either.

Lists without an edit command are reported as skipped, and only make the check fail with
`--strict`.

To check a single patch set without relying on comments, for example against a newer
`--ref`, pass `--mode=check` to `edit-patches git` or `edit-patches archive`. Use
`--mode=refresh` to re-export patches which still apply.

## Fixing

`--fix` upgrades or refreshes patches as is advised, for instance to follow the version bumps of
Renovate:

```sh
aspect edit-patches check --fix
```

Patches which conflict are left as they are, without holding up the others. The exit
status is 3 if there are any, for which the command to resolve them is given.

## In CI

In GitHub Actions, problems are also shown at the affected lists in pull requests. Checks
never run Bazel, so are not held up by a build which is in progress.

Persist `~/.cache/edit-patches/verified` between runs to skip patches which did not change,
without any network requests. It holds nothing but empty files, which are only of use to the
version of Git they were made with, so have the cache key include that. Persisting
`check-cache` and `archive-cache` as well saves downloads for patches which did change, but
takes far more space.

Use `--patch-dir` to limit the check to patch directories of interest.

## Caches

Checks avoid work and network requests where possible:

- Patches found to be fresh are not checked again until they, the tag, commit or
  URL, the checksum of the rule, the version of Git, or the settings patches are
  exported with change. This takes no network requests.
- Otherwise only the commit in question and the files the patches affect are
  fetched, without history. What was fetched is kept, so changing a patch does not
  fetch them again. Servers which do not support this are cloned in full.
- Archives are downloaded once.

Tags, commits and archive URLs are assumed to never change. Branches are looked up
each time.

Nothing is removed from these caches by itself, use
[`edit-patches clean`](commands.md#edit-patches-clean) for that. Abandoned sessions are
only discarded with `--sessions`, as they may hold changes.

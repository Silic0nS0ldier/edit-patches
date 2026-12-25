# Editing patches

[`edit-patches git`](commands.md#edit-patches-git) and
[`edit-patches archive`](commands.md#edit-patches-archive) apply the existing patches as
commits, then open the configured shell in the repository. Exit with status 0 after
committing or cleaning all changes to export the patch set. Exit with a non-zero status to
cancel, which discards the changes and leaves the patch directory unchanged.

The shell is reopened if exporting would lose something: when a rebase or merge is in
progress, another branch is checked out, there are merge commits, or a commit only
changes files outside of `--sub-dir`. If exporting fails for another reason, the
changes are kept for `edit-patches finish`, as with
[sessions](automation.md#sessions).

## Git repositories

`--ref` can also be a commit of a pull request (`refs/pull/123/head`). Patches can be
rebased onto any other upstream commit, which then becomes the base.

Line endings are never converted, whatever `core.autocrlf` is set to, unless a
`.gitattributes` file asks for it.

Pass `--sub-dir path/to/project` when the patches apply relative to a subdirectory of the
repository.

The history is fetched without the files in it, where the server supports this. Git fetches
those once they are needed, so commands such as `git blame` and `git log -p` take a connection.

## Archives

Tar archives with any compression the installed `tar` supports and zip archives, such
as `.whl` and `.jar` files, can be used. `--sub-dir` selects the directory to
initialize as the Git repository and is relative to the extracted archive.

## Patch files

Every `.patch` file in the patch directory is part of the patch set, applied in
order of name. If the directory holds other patches as well, name those to edit with
`--patch`.

Files named the way Git does (`0001-Subject.patch`) are renamed to follow the order
and subject of their commit. Any other name is kept, unless the patches would then no
longer sort in the order they apply. Patches are stored in Git's mailbox format, with
text above the diff becoming the commit message. Those in another format are attributed to
the author of the commit which added them, which a shallow clone may lack.

Patches have to be valid UTF-8. Those which change text in other encodings are not
supported.

## Without Bazel

Only [patch lists](patch-lists.md), and the `check` and `upgrade` commands which rely on
them, require Bazel files. For instance, to edit one of the patches pnpm applies:

```sh
aspect edit-patches archive \
  --patch-dir patches \
  --patch 'rollup@5.0.1.patch' \
  --url 'https://registry.npmjs.org/rollup/-/rollup-5.0.1.tgz' \
  --sub-dir package
```

Tools which expect one patch per dependency need changes to be added to the existing
commit, as each commit becomes a patch. Instead of `check` and `upgrade`, use
`--mode=check` and [`--upgrade-to`](upgrading.md#without-an-edit-command). The latter
renames patches which are named after the version. References to them in the configuration
of other tools, such as `pnpm-workspace.yaml`, are not updated.

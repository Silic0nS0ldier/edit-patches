# Upgrading

[`edit-patches upgrade`](commands.md#edit-patches-upgrade) moves a patch set with an
[edit command](patch-lists.md#edit-commands) above its list to another version:

```sh
aspect edit-patches upgrade --patch-dir patches/rules_go/0.62.0 --version 0.66.0
```

This replaces the version in the edit command, applies the patches to what it then
refers to, and exports them. The version is also replaced in:

- the name of the patch directory, which is moved, and patch files which contain it
- the `version`, `tag`, `url`, `urls` and `strip_prefix` of the rule, and the `version`
  of a `bazel_dep` on the same module
- the `integrity` or `sha256` of the rule, if it fetches the archive in the edit command
- the `commit` of the rule, if it fetches from the repository in the edit command

If something else already bumped the version of the rule, only what remains is
changed. To upgrade every patch set whose rule was bumped, use
[`check --fix`](checking.md#fixing).

## Conflicts

Patches which do not apply to the new version are merged with what changed since the
old one, as `git rebase` would. A shell or session is only opened for conflicts, which
are marked in the affected files, and nothing is changed until these are resolved.

Changes which the new version already has are dropped, along with patches of which nothing
is left. This is pointed out, as the description of a patch may then need an update.

The same goes for passing a new `--ref` or `--url` to `edit-patches git` or
`edit-patches archive`, if there is an edit command which tells the old one. Otherwise
patches can only be merged if the history of the Git repository has the files they were
made from.

## Without an edit command

Pass `--upgrade-to` to `edit-patches git` or `edit-patches archive`, along with the options
for the current version. This does the same, and works
[without Bazel](editing.md#without-bazel) too:

```sh
aspect edit-patches archive \
  --patch-dir patches \
  --patch 'rollup@5.0.1.patch' \
  --url 'https://registry.npmjs.org/rollup/-/rollup-5.0.1.tgz' \
  --sub-dir package \
  --upgrade-to 5.2.0
```

Pass `--old-version` if neither the patch, its directory nor `--ref` is named after it.

If a commit is what is fetched, pass the new one as `--ref` instead, along with `--move-to`
for the new directory. The rule itself is then left for you to update.

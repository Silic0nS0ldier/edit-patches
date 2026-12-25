# edit-patches

Edit a set of `.patch` files as Git commits, interactively or from scripts and AI
agents, and keep the Bazel files which reference them up to date.

## Installation

Requires version 2026.50.66 of the Aspect CLI or later, Git, `curl`, `tar` and `unzip`.
To add the latest release to the `MODULE.aspect` of a repository:

```sh
aspect axl add gh:Silic0nS0ldier/edit-patches
```

Append `@<tag>` for another release, which includes any prerelease. Without a tag, `--yes` is
needed where there is no terminal.

## Usage

Edit patches to a Git repository, or to a tar or zip archive:

```sh
aspect edit-patches git \
  --patch-dir ./patches \
  --repo 'https://github.com/example/project.git' \
  --ref main

aspect edit-patches archive \
  --patch-dir ./patches \
  --url 'https://example.com/project-1.0.tar.gz'
```

This opens a shell in a repository with a commit for each patch. Change the commits as
you like, then exit to export them, or exit with a non-zero status to cancel. Patch
lists in Bazel files are updated to match, and gain a comment with the command to edit
the patches again.

With that comment in place, patches can be moved to another version, and checked for
whether they still apply cleanly:

```sh
aspect edit-patches upgrade --patch-dir patches/rules_go/0.62.0 --version 0.66.0
aspect edit-patches check
```

## Documentation

- [Commands](docs/commands.md): every command and option
- [Editing patches](docs/editing.md): sources, how patch files are named, and use without Bazel
- [Patch lists](docs/patch-lists.md): which Bazel files are updated, and how
- [Upgrading](docs/upgrading.md): what changes when moving to another version
- [Checking](docs/checking.md): finding outdated patches, caches, and use in CI
- [Scripts and AI agents](docs/automation.md): non-interactive use and exit statuses
- [Configuration](docs/configuration.md): changing defaults, and tips for failed builds
- [Development](docs/development.md): working on edit-patches itself

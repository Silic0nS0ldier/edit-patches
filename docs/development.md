# Development

```sh
bazel test //...
```

`aspect unit-test` runs just the [unit tests](../.aspect/unit_test.axl), which take
no time. To try changes in another repository, refer to a checkout in its `MODULE.aspect`:

```starlark
axl_local_dep(
    name = "edit_patches",
    path = "../edit-patches",
    auto_use_tasks = True,
    auto_use_features = True,
)
```

## Command reference

[commands.md](commands.md) is [generated](../.aspect/docs.axl) from the descriptions in
[edit_patches.axl](../edit_patches.axl). Run `aspect docs` after changing those, which
a test checks for.

## Formatting

Run `dprint fmt` to format everything. Besides [dprint](https://dprint.dev), this takes
Buildifier and [ghafmt](https://github.com/jonathanrainer/ghafmt), which the dev container has.
CI uses the versions in [.devcontainer/dotslash](../.devcontainer/dotslash).

## Releases

Releases are made by running the [Release workflow](../.github/workflows/release.yml) on
`main`. Their notes list the commits since the previous release, so mind the subjects.

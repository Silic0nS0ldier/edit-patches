# Patch lists

When the patch directory is inside a Bazel workspace, the lists which reference
its patches are updated to match the exported files. This covers any
`patches = [...]` (or `*_PATCHES = [...]`) list of labels. Comments, unrelated
entries and the label style are kept.

To add a new patch set to a repository rule or module override, name it with `--rule`. It
gains a `patches` attribute if needed. To leave Bazel files alone entirely, pass
`--update-patch-lists=false`.

## Edit commands

A comment with the command to edit the patches is maintained above each list, unless
`--instructions=false` is passed:

```starlark
git_override(
    module_name = "project",
    remote = "https://github.com/example/project.git",
    tag = "v1.0.0",
    # To edit these patches, run from the workspace root:
    #   aspect edit-patches git --patch-dir=third_party/project --repo=https://github.com/example/project.git --ref=v1.0.0
    patches = [
        "//third_party/project:0001-Fix-build.patch",
    ],
    patch_strip = 1,
)
```

The wording, and whatever precedes `edit-patches`, can be changed freely as long
as the command stays on one line. A user name and password in the URL are left out, but
tokens elsewhere in it, such as in the query string, are not.

Once every patch is removed the list and edit command are kept, so that patches can be added
again. Remove these by hand if there is no need for that.

## Which files are read

The repository is never searched for patch lists. Only `MODULE.bazel`,
`WORKSPACE`, the files they include or load (directly or not), and the `BUILD` file
of the patch directory's package are read, as external repositories can only be
defined from there. The time taken does not depend on the size of the repository.
Use `--bazel-file` to add a file which is not reachable this way.

## Limitations

Lists which are built from anything but string literals cannot be updated. Neither can
tuples, and lists which are values of a dictionary (`{"patches": [...]}`). References to
removed patches elsewhere in the files which are read, such as in `exports_files`, are
reported but not changed.

# Configuration

The defaults of any [option](commands.md) can be changed for a repository in
`.aspect/config.axl`, or for yourself in `~/.aspect/config.axl`:

```starlark
load("@edit_patches//settings.axl", "EditPatchesSettings")

def config(ctx: ConfigContext):
    ctx.tasks["edit-patches/check"].args.strict = True
    for name in ["git", "archive"]:
        ctx.tasks["edit-patches/" + name].args.instructions = False

    # How the Aspect CLI is called in edit instructions and advice.
    ctx.traits[EditPatchesSettings].program = "aspect"

    # Where caches and sessions are kept, instead of ~/.cache/edit-patches.
    ctx.traits[EditPatchesSettings].cache_dir = "/mnt/cache/edit-patches"
```

## Tips

When `aspect build`, or another task which runs Bazel, fails as a patch does not apply, a
tip gives the command which tells why and how to resolve it. To turn this off, set
`auto_use_features = False` in `MODULE.aspect`, or silence the tip `patch-conflict`.

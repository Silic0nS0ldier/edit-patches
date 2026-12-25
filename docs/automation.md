# Scripts and AI agents

Without a terminal, or when the environment indicates that an AI agent runs the command,
editing patches starts a session rather than a shell. In CI, where nobody would complete a
session, patches are only checked, or refreshed by `edit-patches upgrade`. Agents which run
in CI do get a session. Pass `--mode` to [choose](commands.md#edit-patches-git) regardless.

## Sessions

`--mode=start` prepares a worktree and returns. It prints where that is to stdout, followed
by the commands to continue with:

```
status: ready
session: /home/me/.cache/edit-patches/sessions/session-...
worktree: /home/me/.cache/edit-patches/sessions/session-.../worktree
base: <commit>
```

Commit changes in the worktree, then export them with
`edit-patches finish --session <session>` or discard them with
`edit-patches abort --session <session>`. The status is `conflict` if a patch does
not apply; resolve it in the worktree and run `git am --continue`, or `git am --skip` if
nothing is left of the patch, before continuing.

## Exit statuses

| Exit status | Meaning                                                               |
| ----------- | --------------------------------------------------------------------- |
| 0           | Success, or patches are fresh.                                        |
| 1           | Failure, or patches are stale.                                        |
| 2           | Invalid arguments.                                                    |
| 3           | Patches do not apply. If a session was started, it awaits resolution. |

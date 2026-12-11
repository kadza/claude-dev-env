# `post-link.sh` runs inside the container, not on the host

ADR 0037 originally ran the optional `post-link.sh` hook on the host, right after `seed.sh`/`clone.sh`
create the `.claude` symlink, before `devcontainer up`. Moved to run via `devcontainer exec` after
`up` instead — repo-specific follow-up (e.g. `git update-index --skip-worktree`) is naturally a
container-side operation on the project's git working tree, and a project config may want tools only
guaranteed to exist in the container (the tech toolchain, `bootstrap.sh`'s setup), not whatever happens
to be on the host.

This works because both `$PROJECT` and `$PROJECT_CONFIG` are bind-mounted into the container at the
same absolute path they have on the host (see devcontainer.json's mount comments), so the hook script's
own path and the `"$PROJECT" "$TARGET_DIR"` arguments it receives resolve identically on either side —
no path translation needed to call it via `devcontainer exec --workspace-folder "$PROJECT" --
"$PROJECT_CONFIG/post-link.sh" "$PROJECT" "$TARGET_DIR"`.

The hook's name, arguments, and the fact that `.claude` is already linked by the time it runs are
unchanged from ADR 0037 — only the execution environment moved from host to container.

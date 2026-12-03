# `clone` stops after `devcontainer up`, does not exec a shell in

`clone.sh` runs `devcontainer up` and then returns to the host shell, instead of ending with
`exec devcontainer exec ... bash` the way `seed.sh`/`up.sh` do. Unlike `seed`, `clone` leaves injected,
uncommitted files in the working tree (`.devcontainer/`, `.claude/`, optionally `.nvim.lua` — see
clone.sh's own comments) on top of a repo that already has its own history; that's worth reviewing on
the host — `git status`/`git diff` — before stepping into the container. This is the default, not a
flag: there's no case where auto-attaching after a clone is preferable to a quick look first, and `d up
<name>` (or `d up .`) is one extra command away. Rejected: an opt-out flag (e.g. `--no-attach`) with
attach-by-default kept, matching `seed`/`up` — adds a flag for behavior that should just be the default.

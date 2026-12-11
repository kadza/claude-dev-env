#!/usr/bin/env bash
# Runs on the HOST. Scaffolds a new project from a template, starts its devcontainer,
# and drops you into a shell inside where Claude Code is configured.
# Usage: seed.sh <tech> <name> [--project-config <path>] [--project-config-target <rel-path>]
#
# Config repo location: derived from where this script lives and exported so the templates'
# ${localEnv:CLAUDE_DEV_ENV} mount resolves. Always run rebuilds through seed (it re-exports the
# path) so you never have to set CLAUDE_DEV_ENV by hand. Advanced override: set CLAUDE_DEV_ENV to
# mount a config repo other than the one seed.sh lives in.
#
# --project-config <path>: symlinks this project's .claude/ wholesale to an external, unversioned
# directory you manage yourself (a separate git repo you've already cloned), replacing whatever the
# template put there. CLAUDE.md lives inside .claude/ in the project config. The path is
# bind-mounted into the container at the same absolute path via PROJECT_CONFIG_DIR, always exported
# below (pointing at a fixed empty placeholder when this flag is omitted) since the templates mount
# it unconditionally. See docs/adr/0030-0035.
#
# --project-config-target <rel-path>: place the symlink at <rel-path>/.claude instead of the
# project root — for a repo that nests the real project in a subdirectory (e.g. a monorepo's api/).
# Relative to the project root; requires --project-config. See docs/adr/0036.
set -euo pipefail

PROJECT_CONFIG=""
PROJECT_CONFIG_TARGET=""
POSITIONAL=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-config)
      PROJECT_CONFIG="${2:-}"
      [[ -n "$PROJECT_CONFIG" ]] || { echo "error: --project-config requires a path" >&2; exit 1; }
      shift 2 ;;
    --project-config-target)
      PROJECT_CONFIG_TARGET="${2:-}"
      [[ -n "$PROJECT_CONFIG_TARGET" ]] || { echo "error: --project-config-target requires a path" >&2; exit 1; }
      shift 2 ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done
set -- "${POSITIONAL[@]}"

TECH="${1:-}"
NAME="${2:-}"
if [[ -z "$TECH" || -z "$NAME" ]]; then
  echo "usage: seed <tech> <name> [--project-config <path>] [--project-config-target <rel-path>]" >&2
  exit 1
fi
if [[ -n "$PROJECT_CONFIG_TARGET" ]]; then
  [[ -n "$PROJECT_CONFIG" ]] || { echo "error: --project-config-target requires --project-config" >&2; exit 1; }
  case "$PROJECT_CONFIG_TARGET" in
    /*) echo "error: --project-config-target must be relative to the project root, not absolute: $PROJECT_CONFIG_TARGET" >&2; exit 1 ;;
    *..*) echo "error: --project-config-target must not contain '..': $PROJECT_CONFIG_TARGET" >&2; exit 1 ;;
  esac
fi

# Resolve this script's real location through any symlink chain (seed is meant to be symlinked
# onto PATH, e.g. ~/.local/bin/seed), so the config-repo path is the clone, not the bin dir.
SOURCE="${BASH_SOURCE[0]}"
while [[ -h "$SOURCE" ]]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ "$SOURCE" != /* ]] && SOURCE="$DIR/$SOURCE"
done
SELF="$(cd -P "$(dirname "$SOURCE")" && pwd)"
CLAUDE_DEV_ENV="${CLAUDE_DEV_ENV:-$SELF}"
export CLAUDE_DEV_ENV

TEMPLATE="$CLAUDE_DEV_ENV/templates/$TECH"
PROJECT="$HOME/projects/$NAME"
STATE="$HOME/claude-state/$NAME"

# --- preconditions ---
[[ -d "$CLAUDE_DEV_ENV" && -f "$CLAUDE_DEV_ENV/bootstrap.sh" ]] || {
  echo "error: config repo not found at CLAUDE_DEV_ENV=$CLAUDE_DEV_ENV" >&2
  echo "       clone claude-dev-env to that path, or set CLAUDE_DEV_ENV to where it lives." >&2
  echo "       this must be a real host path — it gets bind-mounted into every container." >&2
  exit 1
}
[[ -d "$TEMPLATE" ]] || { echo "error: no template for '$TECH' at $TEMPLATE" >&2; exit 1; }
command -v devcontainer >/dev/null 2>&1 || { echo "error: 'devcontainer' CLI not on PATH (npm i -g @devcontainers/cli)" >&2; exit 1; }
[[ -n "${SSH_AUTH_SOCK:-}" ]] || echo "warning: SSH_AUTH_SOCK unset — is ssh-agent running with your key loaded? git over SSH in the container may fail." >&2
if [[ -n "$PROJECT_CONFIG" ]]; then
  [[ -d "$PROJECT_CONFIG" ]] || { echo "error: --project-config path not found: $PROJECT_CONFIG" >&2; exit 1; }
  PROJECT_CONFIG="$(cd "$PROJECT_CONFIG" && pwd)"
fi

# Project config mount source (docs/adr/0033): always exported, pointing at --project-config when
# given or a fixed empty placeholder otherwise — the templates mount PROJECT_CONFIG_DIR
# unconditionally, and a bind mount's source must always exist.
PROJECT_CONFIG_EMPTY="$HOME/.claude-project-config-empty"
mkdir -p "$PROJECT_CONFIG_EMPTY"
export PROJECT_CONFIG_DIR="${PROJECT_CONFIG:-$PROJECT_CONFIG_EMPTY}"

# --- scaffold (new project) or resume (existing) ---
if [[ -e "$PROJECT" ]]; then
  echo "seed: $PROJECT exists — resuming (rebuild/reconnect), skipping scaffold."
else
  mkdir -p "$PROJECT"
  cp -R "$TEMPLATE/." "$PROJECT/"        # includes .devcontainer, .claude, .gitignore
  git -C "$PROJECT" init -q
  git -C "$PROJECT" add -A
  git -C "$PROJECT" commit -qm "Seed $NAME from $TECH template"
fi

# Project config (docs/adr/0030): replace .claude/ wholesale with a symlink into the external
# directory, so edits made from inside the container write back there automatically. CLAUDE.md
# lives inside .claude/ in the project config. Lands at the project root unless
# --project-config-target says otherwise (docs/adr/0036).
if [[ -n "$PROJECT_CONFIG" ]]; then
  TARGET_DIR="$PROJECT"
  [[ -z "$PROJECT_CONFIG_TARGET" ]] || TARGET_DIR="$PROJECT/$PROJECT_CONFIG_TARGET"
  mkdir -p "$TARGET_DIR"
  rm -rf "$TARGET_DIR/.claude"
  ln -s "$PROJECT_CONFIG/.claude" "$TARGET_DIR/.claude"
  echo "seed: linked .claude/ to project config at $PROJECT_CONFIG (in ${PROJECT_CONFIG_TARGET:-project root})"
fi

# Persisted Claude state (§9). Mount targets must pre-exist; idempotent.
#   projects/    → ~/.claude/projects  (session transcripts, memory)
#   claude.json  → ~/.claude.json      (theme/onboarding/trust/history)
# Just guarantee the file exists so the bind mount resolves; bootstrap.sh (in-container) injects
# the UI defaults (dark mode + onboarding) from general/claude.json on every run.
mkdir -p "$STATE/projects"
[[ -f "$STATE/claude.json" ]] || printf '{}\n' > "$STATE/claude.json"

# Shared screenshot inbox (global, not per-project): macOS screenshots saved to ~/claude-shots on the
# host appear in every container at ~/.claude-shots. Mount source must pre-exist; idempotent.
mkdir -p "$HOME/claude-shots"

# --- container-name collision guard ---
# devcontainer.json names the container after the project folder (runArgs: --name
# ${localWorkspaceFolderBasename}, i.e. $NAME here). If a container by that name already exists
# but isn't this project's own (mismatched/missing devcontainer.local_folder label — a stale
# leftover from an interrupted run, or an unrelated container), `devcontainer up` fails deep
# inside a `docker run --name` conflict with an opaque Docker error. Catch it here instead.
if command -v docker >/dev/null 2>&1 && docker inspect "$NAME" >/dev/null 2>&1; then
  EXISTING_FOLDER="$(docker inspect -f '{{index .Config.Labels "devcontainer.local_folder"}}' "$NAME" 2>/dev/null || true)"
  if [[ "$EXISTING_FOLDER" != "$PROJECT" ]]; then
    echo "error: a container named '$NAME' already exists but isn't this project's devcontainer" >&2
    echo "       (devcontainer.local_folder: '${EXISTING_FOLDER:-<none>}', expected '$PROJECT')." >&2
    echo "       remove it first if it's stale: docker rm -f $NAME" >&2
    exit 1
  fi
fi

# --- up ---
devcontainer up --workspace-folder "$PROJECT"

# Optional post-link hook (docs/adr/0037): project config can supply its own post-link.sh for
# repo-specific follow-up (e.g. a cloned repo that already tracks .claude/settings.json upstream
# needs `git update-index --skip-worktree` + a .git/info/exclude entry so the symlink doesn't show
# up as local changes). claude-dev-env doesn't know that convention — the project config does. Runs
# inside the container (not the host) since PROJECT_CONFIG and PROJECT are both bind-mounted at the
# same absolute path there too.
if [[ -n "$PROJECT_CONFIG" && -x "$PROJECT_CONFIG/post-link.sh" ]]; then
  devcontainer exec --workspace-folder "$PROJECT" -- "$PROJECT_CONFIG/post-link.sh" "$PROJECT" "$TARGET_DIR"
fi

# --- in ---
exec devcontainer exec --workspace-folder "$PROJECT" bash

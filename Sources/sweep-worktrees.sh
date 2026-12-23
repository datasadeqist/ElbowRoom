#!/bin/bash
# Finds git worktrees under ROOT that hold nothing worth keeping, and removes them with --apply.
# A worktree is kept when ANY of these is true:
#   - it is locked by a process that is still running
#   - a process is running inside it (a terminal, an editor, a dev server)
#   - a Claude Code conversation used it in the last WINDOW_MIN minutes
#   - it changed in the last WINDOW_MIN minutes
#   - it has uncommitted changes (untracked caches, .DS_Store and node_modules are ignored)
#   - its work is neither on a remote branch nor in the default branch (squash merges count)
#   - it holds a private file git ignores (.env, keys, secrets) that the main checkout does not have
# Branches are never deleted, only the extra working folder.
# Env: ROOT (required), WINDOW_MIN (default 240), NO_FETCH=1 skips `git fetch` (used for previews).
# Besides the readable lines it prints "@wt <kind> <path> <reason>", separated by tabs, for the app.
# Kinds: ready, work (uncommitted), local (commits only on this Mac), private, busy.
set -u
APPLY=0; [ "${1:-}" = "--apply" ] && APPLY=1
ROOT="${ROOT:?set ROOT to the folder that holds your git projects}"; ROOT=${ROOT%/}
WINDOW_MIN="${WINDOW_MIN:-240}"
TRANSCRIPTS="${CLAUDE_TRANSCRIPTS:-$HOME/.claude/projects}"
G="/usr/bin/git --no-optional-locks"   # no index refresh, so the activity check stays honest
CACHE='^\?\? (.*/)?(\.playwright-mcp/|\.vitest/|\.DS_Store|[^/]*\.tsbuildinfo|\.package\.resolved|node_modules/?$)'
. "$(cd "$(dirname "$0")" && pwd)/private-files.sh" && type private_only_here >/dev/null || { echo "private-files.sh is missing or broken; nothing removed"; exit 1; }
now=$(date +%s); cutoff=$((now - WINDOW_MIN * 60))
cwds=$(/usr/sbin/lsof -a -d cwd -Fn 2>/dev/null | grep '^n' | cut -c2-)
# Folders a Claude Code conversation worked in (cwd, commands, edited files) recently.
# ponytail: one grep over recent transcripts; paths written as ~ or ../ are not seen.
root_re=$(printf '%s' "$ROOT" | sed 's/[][\.*^$+?(){}|/]/\\&/g')
convo=$(find "$TRANSCRIPTS" -name '*.jsonl' -mmin -"$WINDOW_MIN" -print0 2>/dev/null \
  | xargs -0 grep -ohE '"(cwd|command|file_path|path)":"([^"\\]|\\.)*"' 2>/dev/null \
  | grep -oE "($root_re|$HOME/\.claude/jobs)/[A-Za-z0-9._/-]+" | sort -u)
rm_n=0; keep_n=0
under() { printf '%s\n' "$2" | awk -v w="$1" '$0 == w || index($0, w "/") == 1 {f=1; exit} END {exit !f}'; }

# True when everything the branch changed is already in the default branch, e.g. after a squash merge.
in_default_branch() {
  local w=$1 base="" b mb first pid c f tree
  base=$($G -C "$w" symbolic-ref -q --short refs/remotes/origin/HEAD)
  if [ -z "$base" ]; then
    for b in origin/main origin/master; do $G -C "$w" rev-parse -q --verify "$b" >/dev/null && base=$b && break; done
  fi
  [ -n "$base" ] || return 1
  mb=$($G -C "$w" merge-base "$base" HEAD 2>/dev/null) || return 1
  # Merging the branch works and would change nothing. (With a conflict git fails, but still prints a tree.)
  tree=$($G -C "$w" merge-tree --write-tree "$base" HEAD 2>/dev/null) && [ "$tree" = "$($G -C "$w" rev-parse "$base^{tree}")" ] && return 0
  # Or one commit there is the whole branch, and later work changed the same lines again.
  first=$($G -C "$w" -c core.quotePath=false diff --no-renames --name-only "$mb" HEAD | head -1)
  [ -n "$first" ] || return 1
  pid=$($G -C "$w" diff --no-ext-diff "$mb" HEAD | $G patch-id --stable | cut -d' ' -f1)
  [ -n "$pid" ] || return 1
  c=$($G -C "$w" log -p --no-ext-diff --no-merges --full-diff "$mb..$base" -- ":(top,literal)$first" \
    | $G patch-id --stable | awk -v p="$pid" '$1 == p {print $2; exit}')
  [ -n "$c" ] || return 1
  # A patch id does not see inside binary files, so those must be identical.
  while IFS= read -r f; do
    [ "$($G -C "$w" rev-parse -q --verify "HEAD:$f")" = "$($G -C "$w" rev-parse -q --verify "$c:$f")" ] || return 1
  done < <($G -C "$w" -c core.quotePath=false diff --no-renames --numstat "$mb" HEAD | awk -F'\t' '$1 == "-" && $2 == "-" {print $3}')
}

keep() { echo "KEEP  $1  ($3)"; printf '@wt\t%s\t%s\t%s\n' "$2" "$1" "$3"; keep_n=$((keep_n+1)); }

for repo in "$ROOT"/*/; do
  repo=${repo%/}; [ -d "$repo/.git" ] || continue
  [ "$($G -C "$repo" worktree list | wc -l)" -gt 1 ] || continue
  [ "${NO_FETCH:-0}" = 1 ] || GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=30 GIT_TERMINAL_PROMPT=0 \
    $G -C "$repo" fetch --all --prune -q 2>/dev/null || echo "  (fetch failed: ${repo##*/}, using local remote refs)"
  while read -r w; do
    [ -d "$w" ] || continue
    gd=$($G -C "$w" rev-parse --absolute-git-dir 2>/dev/null) || { keep "$w" busy "not readable"; continue; }
    stale=0
    if [ -f "$gd/locked" ]; then   # a lock from a process that has exited does not protect it
      lpid=$(grep -oE 'pid [0-9]+' "$gd/locked" | grep -oE '[0-9]+')
      if [ -n "$lpid" ] && ! kill -0 "$lpid" 2>/dev/null; then stale=1; else keep "$w" busy "locked"; continue; fi
    fi
    under "$w" "$cwds" && { keep "$w" busy "in use"; continue; }
    under "$w" "$convo" && { keep "$w" busy "Claude Code conversation in the last ${WINDOW_MIN}m"; continue; }
    last=$(stat -f %m "$gd/index" 2>/dev/null || echo 0)
    ct=$($G -C "$w" log -1 --format=%ct 2>/dev/null || echo 0); [ "$ct" -gt "$last" ] && last=$ct
    [ "$last" -gt "$cutoff" ] && { keep "$w" busy "changed in the last ${WINDOW_MIN}m"; continue; }

    st=$($G -C "$w" status --porcelain 2>/dev/null) || { keep "$w" busy "not readable"; continue; }
    dirty=$(printf '%s\n' "$st" | grep . | grep -Evc "$CACHE")
    [ "$dirty" -gt 0 ] && { keep "$w" work "$dirty uncommitted file(s)"; continue; }
    if [ -z "$($G -C "$w" for-each-ref --contains HEAD refs/remotes --count=1 --format=x)" ]; then
      # Without a branch, the commits themselves would be lost, so a squash merge is not enough.
      { $G -C "$w" symbolic-ref -q HEAD >/dev/null && in_default_branch "$w"; } || { keep "$w" local "commits only on this Mac"; continue; }
    fi
    secret=$(private_only_here "$w" "$repo") || { keep "$w" busy "not readable"; continue; }
    [ -n "$secret" ] && { keep "$w" private "only copy of $secret"; continue; }

    if [ $APPLY = 1 ]; then
      [ $stale = 1 ] && $G -C "$w" worktree unlock "$w" 2>/dev/null
      if $G -C "$repo" worktree remove --force "$w" 2>/dev/null; then echo "DEL   $w"; rm_n=$((rm_n+1))
      else echo "FAIL  $w"; keep_n=$((keep_n+1)); fi
    else echo "WOULD DELETE  $w"; printf '@wt\tready\t%s\tnothing left to keep\n' "$w"; rm_n=$((rm_n+1)); fi
  done < <($G -C "$repo" worktree list --porcelain | awk '/^worktree /{print substr($0,10)}' | tail -n +2)
  [ $APPLY = 1 ] && $G -C "$repo" worktree prune
done
echo "summary: $([ $APPLY = 1 ] && echo removed || echo 'would remove') $rm_n, kept $keep_n"

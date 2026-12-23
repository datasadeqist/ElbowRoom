# Shared by cleanup.sh and sweep-worktrees.sh: finds private files (.env, keys, secrets) that a cleanup must not lose.
PRIVATE_RE='(^|/)(\.env[^/]*|\.npmrc|\.netrc|[^/]*\.(pem|key|p8|p12|pfx|jks|keystore|mobileprovision|xcconfig)|[^/]*(secret|credential)[^/]*)$'
PUBLIC_RE='\.(example|sample|template)$'
private_names() { grep -Ei "$PRIVATE_RE" | grep -Eiv "$PUBLIC_RE"; }

# Files git ignores in worktree $1, without folders that tools rebuild.
ignored_files() {
  local p list
  list=$(/usr/bin/git --no-optional-locks -C "$1" -c core.quotePath=false ls-files -oi --exclude-standard --directory) || return 1
  printf '%s\n' "$list" | while IFS= read -r p; do
    case "/$p" in
      /) ;;
      */node_modules/|*/.next/|*/.build/|*/DerivedData/|*/Derived/|*/Pods/|*/.turbo/|*/.venv/|*/__pycache__/) ;;
      */) (cd "$1" && find "${p%/}" -name node_modules -prune -o -type f -print 2>/dev/null) ;;
      *) echo "$p" ;;
    esac
  done
}

# Prints the first private file git ignores in worktree $1 that checkout $2 does not have an identical copy of.
# Fails when it cannot tell; the caller must then keep the worktree.
private_only_here() {
  local w=$1 main=$2 f files
  files=$(ignored_files "$w") || return 1
  files=$(printf '%s\n' "$files" | private_names)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -L "$w/$f" ] && continue
    [ -f "$main/$f" ] && cmp -s "$w/$f" "$main/$f" && continue
    echo "$f"; return 0
  done <<< "$files"
}

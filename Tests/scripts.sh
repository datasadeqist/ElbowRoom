#!/bin/bash
# Checks what the cleanup scripts would remove, against throwaway projects in a temporary home folder.
set -u
SRC="$(cd "$(dirname "$0")/../Sources" && pwd)"
T=$(cd "$(mktemp -d)" && pwd -P); trap 'rm -rf "$T"' EXIT
export HOME="$T/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
  GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
P="$T/projects"; R="$P/app"; W="$R/.claude/worktrees"; mkdir -p "$HOME" "$P"
fails=0; ok() { if eval "$2"; then :; else echo "FAIL $1"; fails=$((fails+1)); fi; }
q() { git "$@" >/dev/null 2>&1 || echo "git $* failed"; }
OLD=$(date -v-30d +%Y%m%d%H%M)
export GIT_AUTHOR_DATE="2026-01-01T00:00:00" GIT_COMMITTER_DATE="2026-01-01T00:00:00"

q init -q --bare "$T/remote.git" -b main; q clone -q "$T/remote.git" "$R"; cd "$R" || exit 1
q checkout -B main
printf '.env*\nnode_modules/\ncache/\n.claude/\n' > .gitignore; seq 1 20 > a.txt; printf '\0one' > logo.bin
echo "KEY=1" > .env; q add .gitignore a.txt logo.bin; q commit -m base; q push -u origin main; q remote set-head origin main
wt() { q worktree add -b "$1" "$W/$1" main; }

for n in merged dirty local secret samesecret nestedsecret linked revived binary; do wt $n; done
q worktree add --detach "$W/detached" main
echo change >> "$W/dirty/a.txt"
(cd "$W/local" && echo mine > mine.txt && q add mine.txt && q commit -m mine)
echo "KEY=2" > "$W/secret/.env"; cp .env "$W/samesecret/.env"
mkdir "$W/nestedsecret/cache"; echo x > "$W/nestedsecret/cache/server.pem"
ln -s "$R" "$W/linked/node_modules"        # shows as untracked: the ignore rule only matches folders
# Squash-merged, then main changed the same line again.
(cd "$W/revived" && sed -i '' 's/^5$/five/' a.txt && q commit -am wip1 && echo end >> a.txt && q commit -am wip2)
q merge --squash revived; q commit -m "squash of revived"; sed -i '' 's/^five$/FIVE/' a.txt; q commit -am "changed again"
# Looks like the squash, but the binary file differs.
(cd "$W/binary" && printf '\0two' > logo.bin && q commit -am bin)
printf '\0three' > logo.bin; q commit -am "other bin"
# The same work as main, but on no branch.
(cd "$W/detached" && sed -i '' 's/^5$/five/' a.txt && echo end >> a.txt && q commit -am "squash twin")
q push origin main
for n in "$W"/*/; do touch -t "$OLD" "$(git -C "$n" rev-parse --absolute-git-dir)/index"; done

out=$(ROOT="$P" WINDOW_MIN=1 bash "$SRC/sweep-worktrees.sh")
kind() { echo "$out" | awk -F'\t' -v p="$W/$1" '$1 == "@wt" && $3 == p {print $2}'; }
for x in merged:ready dirty:work local:local secret:private samesecret:ready nestedsecret:private \
         linked:ready revived:ready binary:local detached:local; do
  n=${x%:*}; ok "$n is $(kind "$n"), want ${x#*:}" "[ '$(kind "$n")' = '${x#*:}' ]"
done
out=$(cd "$W/merged" && ROOT="$P" WINDOW_MIN=1 bash "$SRC/sweep-worktrees.sh"); ok "a folder in use is kept" "[ '$(kind merged)' = busy ]"

# Without its helper the sweep must stop, not remove.
mkdir "$T/broken"; cp "$SRC/sweep-worktrees.sh" "$T/broken/"
ROOT="$P" WINDOW_MIN=1 bash "$T/broken/sweep-worktrees.sh" --apply >/dev/null 2>&1; ok "stops without its helper" "[ -d '$W/merged' ]"

ROOT="$P" WINDOW_MIN=1 bash "$SRC/sweep-worktrees.sh" --apply >/dev/null
ok "apply removes the ready ones" "[ ! -e '$W/merged' ] && [ ! -e '$W/linked' ] && [ ! -e '$W/revived' ]"
ok "apply keeps the rest" "[ -f '$W/secret/.env' ] && [ -d '$W/dirty' ] && [ -d '$W/local' ] && [ -d '$W/binary' ] && [ -d '$W/detached' ]"
ok "what a link points to stays" "[ -f '$R/a.txt' ]"
ok "branches stay" "git -C '$R' rev-parse -q --verify revived >/dev/null"

# Tool caches and Claude job folders.
C="$HOME/.cache"; J="$HOME/.claude/jobs"
mkdir -p "$C"/{idle,fresh,signedin} "$J"/{done,recent,working,unpushed,pushed,key}/tmp
for d in idle fresh signedin; do echo x > "$C/$d/f"; done; echo t > "$C/signedin/token"
for d in "$J"/*/; do echo x > "$d/tmp/f"; echo '{"state": "done", "children": [{"state": "working"}]}' > "$d/state.json"; done
echo '{"state": "working"}' > "$J/working/state.json"; echo k > "$J/key/tmp/.env"
for n in unpushed pushed; do q clone -q "$T/remote.git" "$J/$n/tmp/app"; done
(cd "$J/unpushed/tmp/app" && echo n > n && q add n && q commit -m n)
find "$C" "$J" -exec touch -h -t "$OLD" {} +; touch "$C/fresh/f" "$J/recent/tmp/f"
clean() { env HOME="$HOME" "$@" bash "$SRC/cleanup.sh"; }
pre=$(clean CATS=none DRY=0); ok "nothing picked, nothing done" "echo '$pre' | grep -q '@total 0'"
clean CATS=toolcaches,claudejobs >/dev/null
ok "idle cache goes" "[ ! -e '$C/idle' ]"; ok "used and signed-in caches stay" "[ -e '$C/fresh/f' ] && [ -e '$C/signedin/token' ]"
ok "finished jobs go, their records stay" "[ ! -e '$J/done/tmp' ] && [ ! -e '$J/pushed/tmp' ] && [ -f '$J/done/state.json' ]"
for n in recent working unpushed key; do ok "job $n stays" "[ -e '$J/$n/tmp/f' ]"; done

# Build folders in the temporary folder.
B="$T/tmp"; mkdir -p "$B"/{xcode,open,new,noplist}/Build "$B"/work/swift "$B"/notes
for n in xcode open new; do plutil -create xml1 "$B/$n/info.plist"; plutil -insert WorkspacePath -string /x "$B/$n/info.plist"; done
touch "$B/work/swift/build.db" "$B/work/swift/workspace-state.json" "$B/work/keep.txt" "$B/notes/build.db" "$B/open/log"
ln -s "$R" "$B/link"; find "$B" -exec touch -h -t "$OLD" {} +; touch "$B/new/Build/x"
exec 9< "$B/open/log"; clean CATS=tmpbuilds TMP_ROOT="$B" >/dev/null; exec 9<&-
ok "old builds go" "[ ! -e '$B/xcode' ] && [ ! -e '$B/work/swift' ]"
for n in open new noplist notes work/keep.txt link; do ok "temp $n stays" "[ -e '$B/$n' ]"; done

# Mole's preview without what other rows count.
printf '%s\n' '# head' "$HOME/Library/Developer/Xcode/DerivedData/x  # 98GB" "$HOME/Library/Caches/foo  # 2MB" "$HOME/.npm/_logs  # 5MB" '/opt/x  # 10KB' > "$T/list"
eval "$(sed -n '/^mole_kb() {/,/^}/p' "$SRC/cleanup.sh")"; H="$HOME"; PROJ="$P"
ok "mole overlap: $(mole_kb "$T/list")" "[ '$(mole_kb "$T/list")' = 2058 ]"

[ $fails = 0 ] && echo "scripts: all checks passed" || { echo "$fails failed"; exit 1; }

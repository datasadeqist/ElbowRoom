#!/bin/bash
# ElbowRoom cleanup. Only removes things that rebuild themselves or hold no unsaved work,
# and never reads macOS-protected folders unless asked:
#   PROJECT_DIR=/path  folder with your git projects (macOS may ask once if it is on the Desktop)
#   MOLE=1             Mole deep clean, if Mole is installed (may ask for other apps' data)
# DRY=1 prints "@est <key> <KB>" per category, or "@busy <key> <KB>" while it is in use and would be
# skipped, plus "@review" lines for big folders it never cleans. Otherwise CATS="a,b" picks categories
# and "@step <key>" marks progress. A category in use is skipped.
set -u
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
DRY="${DRY:-0}"; CATS=",${CATS:-},"; MOLE="${MOLE:-0}"
H="$HOME"; PROJ="${PROJECT_DIR:-}"; PROJ=${PROJ%/}; CODE=0; [ -n "$PROJ" ] && [ -d "$PROJ" ] && CODE=1
HERE="$(cd "$(dirname "$0")" && pwd)"; SWEEP="$HERE/sweep-worktrees.sh"
. "$HERE/private-files.sh" && type private_names >/dev/null || { echo "private-files.sh is missing or broken; nothing cleaned"; exit 1; }
WT_PATHS=""; TMP_ROOT="${TMP_ROOT:-/private/tmp}"
busy() { pgrep -fq "$1"; }
sumkb() { awk '{s+=$1} END{print s+0}'; }
want() { [ "$DRY" = 1 ] || [[ "$CATS" == *",$1,"* ]]; }
est() { echo "@est $1 $2"; }
step() { echo "@step $1"; }
inuse() { [ "$DRY" = 1 ] && echo "@busy $1 $2"; }
review() { [ "$2" -ge 976563 ] && printf '@review\t%s\t%s\t%s\n' "$1" "$2" "$3"; }   # 1 GB and up: name, KB, path
kb() { du -sk "$@" 2>/dev/null | sumkb; }
remove_list() { while IFS= read -r x; do [ -n "$x" ] && rm -rf "$x" && echo "  removed $x"; done; }
old_files() { find "$@" -type f -mtime +7 2>/dev/null; }   # untouched for a week

# 1. App caches older than a week. com.apple.* is skipped: macOS manages it and some of it is protected.
caches() {
  local dirs; dirs=$(find "$H/Library/Caches" -mindepth 1 -maxdepth 1 ! -name 'com.apple.*' ! -name Homebrew 2>/dev/null)
  if [ "$DRY" = 1 ]; then est caches "$(echo "$dirs" | tr '\n' '\0' | xargs -0 -I{} find {} -type f -mtime +7 -print0 2>/dev/null | xargs -0 du -k 2>/dev/null | sumkb)"
  else step caches; echo "$dirs" | while read -r d; do [ -n "$d" ] && old_files "$d" -delete; done; fi
}

# 2. Log files older than a week.
logs() {
  if [ "$DRY" = 1 ]; then est logs "$(old_files "$H/Library/Logs" -print0 | xargs -0 du -k 2>/dev/null | sumkb)"
  else step logs; old_files "$H/Library/Logs" ! -name 'ElbowRoom*.log' -delete; fi
}

# 3. Download caches of developer tools (npm, npx, Homebrew, pnpm).
devcaches() {
  if [ "$DRY" = 1 ]; then
    local k=0; [ -d "$H/.npm" ] && k=$(du -sk "$H/.npm/_cacache" 2>/dev/null | sumkb)
    busy '\.npm/_npx' || k=$((k + $(du -sk "$H/.npm/_npx" 2>/dev/null | sumkb)))
    command -v brew >/dev/null && k=$((k + $(du -sk "$(brew --cache)" 2>/dev/null | sumkb)))
    [ "$k" -gt 0 ] && est devcaches "$k"; return
  fi
  step devcaches
  command -v npm >/dev/null && npm cache clean --force >/dev/null 2>&1
  busy '\.npm/_npx' || rm -rf "$H/.npm/_npx"
  command -v brew >/dev/null && brew cleanup --prune=all -s >/dev/null 2>&1
  command -v pnpm >/dev/null && pnpm store prune >/dev/null 2>&1
}

# 4. Xcode build files.
xcode() {
  local dd="$H/Library/Developer/Xcode/DerivedData"; [ -d "$dd" ] || return
  if busy xcodebuild || busy 'Xcode.app/Contents/MacOS/Xcode'; then inuse xcode "$(kb "$dd")"; return; fi
  if [ "$DRY" = 1 ]; then est xcode "$(du -sk "$dd" | sumkb)"; else step xcode; rm -rf "$dd"; fi
}

# 4b. Xcode and Swift build folders left in the shared temporary folder, mostly by coding agents that
#     build with their own -derivedDataPath or --scratch-path. Only folders with the marks of a build,
#     yours, with no open file inside and nothing written for 4 hours.
is_build() {
  { [ -d "$1/Build" ] && plutil -extract WorkspacePath raw -o - "$1/info.plist" >/dev/null 2>&1; } ||   # DerivedData
    { [ -f "$1/build.db" ] && [ -f "$1/workspace-state.json" ]; }                                       # SwiftPM
}
tmpbuilds() {
  local d list="" open; open=$(lsof -Fn 2>/dev/null | sed -n 's/^n//p' | grep -F "$TMP_ROOT/")
  while IFS= read -r d; do
    is_build "$d" || continue
    echo "$open" | awk -v d="$d/" 'index($0 "/", d) == 1 {f=1; exit} END {exit !f}' && continue
    [ -n "$(find "$d" -mmin -240 -print -quit 2>/dev/null)" ] && continue
    list+=$'\n'"$d"
  done < <(find "$TMP_ROOT" -mindepth 1 -maxdepth 3 -type d -user "$(id -u)" 2>/dev/null)
  TMP_PATHS=$list
  list=$(echo "$list" | grep .) || return
  if [ "$DRY" = 1 ]; then est tmpbuilds "$(echo "$list" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb)"
  else step tmpbuilds; echo "$list" | remove_list; fi
}

# 5. Apps and data inside iPhone simulators (the simulators stay).
simulators() {
  [ -d "$H/Library/Developer/CoreSimulator/Devices" ] && command -v xcrun >/dev/null || return
  if busy xcodebuild || busy Simulator.app || xcrun simctl list devices booted 2>/dev/null | grep -q Booted; then
    inuse simulators "$(kb "$H"/Library/Developer/CoreSimulator/Devices/*/data)"; return; fi
  if [ "$DRY" = 1 ]; then est simulators "$(du -sk "$H"/Library/Developer/CoreSimulator/Devices/*/data 2>/dev/null | sumkb)"
  else step simulators; xcrun simctl delete unavailable; xcrun simctl erase all; fi
}

# 6. Web builds (.next folders): GitHub Actions runners in the home folder, plus your projects.
#    Skipped where a process is running inside the project (e.g. a dev server).
cwds() { lsof -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'; }
webbuild() {
  local list=""
  busy Runner.Worker || list=$(find "$H"/actions-runner*/_work -maxdepth 5 -type d -name .next -prune 2>/dev/null |
    while read -r c; do [ -f "${c%/.next}/package.json" ] && echo "$c"; done)
  if [ "$CODE" = 1 ] && [ -d "$PROJ" ]; then
    local used; used=$(cwds)
    while read -r c; do
      [ -f "${c%/.next}/package.json" ] || continue   # only real JavaScript builds
      echo "$used" | grep -qF "${c%/.next}" || list+=$'\n'"$c"
    done < <(find "$PROJ" -maxdepth 6 \( -name node_modules -o -name .git \) -prune -o -type d -name .next -print -prune 2>/dev/null)
  fi
  # Copies removed by the worktrees step are already counted there.
  [ -n "$WT_PATHS" ] && list=$(echo "$list" | grep -vF "$WT_PATHS")
  list=$(echo "$list" | grep .) || return
  if [ "$DRY" = 1 ]; then est webbuild "$(echo "$list" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb)"
  else step webbuild; echo "$list" | remove_list; fi
}

# 6b. Installed packages (node_modules) in project copies that are kept but untouched for a week
#     and have nothing running inside. Reinstalled with npm/pnpm install when work resumes.
deps() {
  [ "$CODE" = 1 ] && [ -d "$PROJ" ] || return
  local used list="" cutoff=$(( $(date +%s) - 7 * 86400 )); used=$(cwds)
  for repo in "$PROJ"/*/; do
    [ -d "$repo/.git" ] || continue
    while read -r w; do
      [ -d "$w/node_modules" ] || continue
      [ -n "$WT_PATHS" ] && echo "$WT_PATHS" | grep -qxF "$w" && continue
      echo "$used" | grep -qF "$w" && continue
      local idx; idx=$(git -C "$w" rev-parse --path-format=absolute --git-path index 2>/dev/null)
      [ "$(stat -f %m "$idx" 2>/dev/null || echo 0)" -lt "$cutoff" ] && list+=$'\n'"$w/node_modules"
    done < <(git -C "$repo" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | tail -n +2)
  done
  list=$(echo "$list" | grep .) || return
  if [ "$DRY" = 1 ]; then est deps "$(echo "$list" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb)"
  else step deps; echo "$list" | remove_list; fi
}

# 7. Old project copies (git worktrees): all work committed and pushed or merged, nothing running
#    inside, no Claude Code conversation using it in the last 4 hours. See sweep-worktrees.sh.
worktrees() {
  [ "$CODE" = 1 ] && [ -f "$SWEEP" ] || return
  local out; out=$(ROOT="$PROJ" NO_FETCH=$DRY WINDOW_MIN=240 bash "$SWEEP" $([ "$DRY" = 1 ] || echo --apply))
  echo "$out" | grep -E '^(DEL|WOULD|FAIL|@wt)|summary'
  if [ "$DRY" = 1 ]; then
    local paths; paths=$(echo "$out" | sed -n 's/^WOULD DELETE  //p'); WT_PATHS=$paths
    est worktrees "$( [ -n "$paths" ] && echo "$paths" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb || echo 0)"
  fi
}

# 8. Tool caches in ~/.cache. A tool's folder goes only when nothing in it was read or written for
#    two weeks, no process runs inside it, and it holds no sign-in token or key.
idle() { [ -z "$(find "$1" -type f \( -mtime -"$2" -o -atime -"$2" \) -print -quit 2>/dev/null)" ]; }
running_in() { echo "$USED" | awk -v d="$1" '$0 == d || index($0, d "/") == 1 {f=1; exit} END {exit !f}'; }
toolcaches() {
  local d list=""; USED=$(cwds)
  for d in "$H"/.cache/*/; do
    d=${d%/}; [ -d "$d" ] && [ ! -L "$d" ] || continue
    running_in "$d" && continue
    idle "$d" 14 || continue
    find "$d" -maxdepth 4 -type f 2>/dev/null | grep -Eiq '/[^/]*(token|auth)[^/]*$' && continue
    [ -n "$(find "$d" -type f 2>/dev/null | private_names | head -1)" ] && continue
    list+=$'\n'"$d"
  done
  CACHE_PATHS=$list
  list=$(echo "$list" | grep .) || return
  if [ "$DRY" = 1 ]; then est toolcaches "$(echo "$list" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb)"
  else step toolcaches; echo "$list" | remove_list; fi
}

# 9. Scratch folders of finished Claude Code background jobs (~/.claude/jobs/*/tmp), idle for 3 days.
#    Kept when a git copy inside has work that is not on a remote, or there is a private file.
#    The job's own record stays. Off by default in the app: scratch files cannot be rebuilt.
repo_saved() {
  local g="/usr/bin/git --no-optional-locks -C"
  [ -d "$1/.git" ] || return 1   # a worktree of another project: the worktrees step decides about it
  local st; st=$($g "$1" status --porcelain 2>/dev/null) || return 1
  [ -z "$st" ] && [ -z "$($g "$1" stash list 2>/dev/null)" ] || return 1
  local ahead; ahead=$($g "$1" log --oneline --max-count=1 HEAD --branches --tags --not --remotes 2>/dev/null) || return 1
  [ -z "$ahead" ]
}
job_done() {
  local d=$1 g
  [ -d "$d/tmp" ] && [ ! -L "$d/tmp" ] && [ -n "$(ls -A "$d/tmp" 2>/dev/null)" ] || return 1
  [ "$(plutil -extract state raw -o - "$d/state.json" 2>/dev/null)" = "done" ] || return 1
  [ -z "$(find "$d/state.json" -mtime -3)" ] && [ -z "$(find "$d/tmp" -mtime -3 -print -quit 2>/dev/null)" ] || return 1
  running_in "$d" && return 1
  [ -n "$(find "$d/tmp" -name node_modules -prune -o -type f -print 2>/dev/null | private_names | head -1)" ] && return 1
  while IFS= read -r g; do repo_saved "${g%/.git}" || return 1; done \
    < <(find "$d/tmp" -name node_modules -prune -o -name .git -print -prune 2>/dev/null)
}
claudejobs() {
  [ -d "$H/.claude/jobs" ] || return
  local d list=""; USED=$(cwds)
  for d in "$H"/.claude/jobs/*/; do d=${d%/}; job_done "$d" && list+=$'\n'"$d/tmp"; done
  JOB_PATHS=$list
  list=$(echo "$list" | grep .) || return
  if [ "$DRY" = 1 ]; then est claudejobs "$(echo "$list" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | sumkb)"
  else step claudejobs; echo "$list" | remove_list; fi
}

# 10. Mole deep clean (optional). What the rows above already count is left out of its size.
# ponytail: Mole's share of ~/Library/Caches can still overlap the App caches row, which is small.
mole() {
  [ "$MOLE" = 1 ] && command -v mo >/dev/null || return
  if [ "$DRY" = 1 ]; then
    local list="$H/.config/mole/clean-list.txt" start out; start=$(date +%s)
    out=$(mo clean --dry-run </dev/null 2>&1 | sed $'s/\x1b\\[[0-9;]*[a-zA-Z]//g')
    if [ "$(stat -f %m "$list" 2>/dev/null || echo 0)" -ge "$start" ]; then est mole "$(mole_kb "$list")"
    else est mole "$(echo "$out" | awk '/Potential space:/{v=$3; n=v+0; u=v
      gsub(/[0-9.]/,"",u); m=(u=="GB")?1048576:(u=="MB")?1024:(u=="KB")?1:0; printf "%d", n*m}')"; fi
  else step mole; mo clean </dev/null >/dev/null 2>&1; fi
}
# Adds up a Mole preview list ("/path  # 12.3MB") without the folders other rows cover.
mole_kb() {
  awk -v h="$H" -v p="$PROJ" 'BEGIN {
      n = split("/Library/Logs/|/Library/Developer/Xcode/DerivedData|/Library/Developer/CoreSimulator/Devices|/.npm|/Library/Caches/Homebrew|/Library/pnpm|/.cache/|/.claude/jobs/", c, "|") }
    /^\// && (i = index($0, "  # ")) {
      path = substr($0, 1, i - 1); v = substr($0, i + 4)
      for (k = 1; k <= n; k++) if (index(path, h c[k]) == 1) next
      if (p != "" && index(path, p "/") == 1) next
      m = (v ~ /^[0-9.]+ ?TB/) ? 1073741824 : (v ~ /^[0-9.]+ ?GB/) ? 1048576 : (v ~ /^[0-9.]+ ?MB/) ? 1024 : (v ~ /^[0-9.]+ ?KB/) ? 1 : 0
      s += (v + 0) * m }
    END { printf "%d", s }' "$1"
}

# Big folders worth a look. Only measured, never cleaned.
review_all() {
  local d k all
  [ -d "$H/Library/Developer/Xcode/Archives" ] && review "Xcode archives" "$(kb "$H/Library/Developer/Xcode/Archives")" "$H/Library/Developer/Xcode/Archives"
  # Another app's data: macOS may ask, so only with Mole on, which already needs that access.
  d="$H/Library/Containers/com.docker.docker"; [ "$MOLE" = 1 ] && [ -d "$d" ] && review "Docker" "$(kb "$d")" "$d"
  # Everything in the temporary folder that is big and stays, less the build folders counted above.
  while read -r k d; do
    [ "$k" -ge 976563 ] && [ "$d" != "$TMP_ROOT" ] || continue
    while IFS= read -r t; do case "$t" in "$d"|"$d"/*) k=$((k - $(kb "$t")));; esac; done <<< "$TMP_PATHS"
    review "Temporary: ${d##*/}" "$k" "$d"
  done < <(du -xk -d1 "$TMP_ROOT" 2>/dev/null)
  while read -r k d; do
    echo "$CACHE_PATHS" | grep -qxF "$d" || review "${d##*/} cache" "$k" "$d"
  done < <(du -sk "$H"/.cache/*/ 2>/dev/null | sed 's#/$##')
  while read -r k d; do
    echo "$JOB_PATHS" | grep -qxF "$d" || review "Claude job ${d%/tmp}" "$k" "$d"
  done < <(du -sk "$H"/.claude/jobs/*/tmp 2>/dev/null) | sed "s#Claude job $H/.claude/jobs/#Claude job #"
}

CACHE_PATHS=""; JOB_PATHS=""; TMP_PATHS=""
echo "== ElbowRoom $(date '+%F %T') $([ "$DRY" = 1 ] && echo PREVIEW || echo "CLEAN $CATS")"
ALL="caches logs devcaches xcode tmpbuilds simulators worktrees webbuild deps toolcaches claudejobs mole"
RUN=""; for c in $ALL; do want $c && RUN="$RUN $c"; done
echo "@total $(echo $RUN | wc -w | tr -d ' ')"
for c in $RUN; do [ "$DRY" = 1 ] && echo "@check $c"; $c; [ "$DRY" = 1 ] || echo "@done $c"; done
[ "$DRY" = 1 ] && review_all
echo "== done"

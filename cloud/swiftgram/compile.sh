#!/bin/bash
# Compiles Swiftgram on GitHub's Intel Mac, from the Swiftgram checkout.
#
#     compile.sh main     compile, but stop once the main app code (TelegramUI) is done so it can be saved
#     compile.sh finish   carry on to the finished app
#
# Writes finished=true|false to GITHUB_OUTPUT. Exits non-zero if the build failed, ran out of time or was about to
# run out of memory. A Mac that runs out of memory dies without a log or a save, so this stops before that.
# Needs: RUNNER_TEMP, BUILD_NUMBER, HOME. STARTED is when the job's compile began (seconds since 1970).
set -euo pipefail

phase="$1"
root="$HOME/swiftgram-bazel-root"
cache="$HOME/swiftgram-bazel-cache"
log="$RUNNER_TEMP/build-$phase.log"
why="$RUNNER_TEMP/stopped-$phase"
tick="${TICK:-10}"
deadline=$(( ${STARTED:-$(date +%s)} + ${TIME_LIMIT:-18600} ))
max_swap_mb="${MAX_SWAP_MB:-14000}"
min_disk_mb="${MIN_DISK_MB:-8000}"
begun=$(date +%s)
rm -f "$why"; : > "$log"

swap_mb() { sysctl -n vm.swapusage 2>/dev/null | sed -n 's/.*used = \([0-9]*\).*/\1/p'; }
disk_mb() { df -m "$HOME" | awk 'NR==2 {print $4}'; }
memory_report() {
  echo "[memory] $(date -u +%H:%M:%S) swap $(swap_mb) MB, disk free $(disk_mb) MB; largest:" \
    "$(ps -axo rss=,comm= | sort -rn | head -3 | awk '{n=$2; sub(".*/", "", n); printf "%s %d MB; ", n, $1/1024}')"
}
stop_build() {
  asked=$(date +%s)
  echo "$1" > "$why"
  # Interrupting the client stops the build and leaves the server idle.
  pkill -TERM -f 'bazel-9[^ ]* .*build Telegram/Swiftgram' || true
}
main_app_done() {
  compgen -G "$root/*/execroot/*/bazel-out/*/bin/submodules/TelegramUI/libTelegramUI.*" > /dev/null
}

nice -n 10 python3 build-system/Make/Make.py --overrideXcodeVersion --bazelUserRoot="$root" --cacheDir="$cache" \
  build --continueOnError --configurationPath="$RUNNER_TEMP/config.json" \
  --codesigningInformationPath="$RUNNER_TEMP/stand-in" \
  --buildNumber="$BUILD_NUMBER" --configuration=release_arm64 >> "$log" 2>&1 &
build=$!
tail -f "$log" | grep --line-buffered -E '^\[[0-9,]+ / |^INFO: (Elapsed|Build)|ERROR:|error:' &
progress=$!

ticks=0
asked=0
while kill -0 "$build" 2>/dev/null; do
  sleep "$tick"
  ticks=$(( ticks + 1 ))
  if (( ticks % 6 == 0 )); then memory_report; fi
  if [[ -e "$why" ]]; then
    # Already asked to stop: insist after five minutes.
    if (( $(date +%s) - asked > 300 )); then
      pkill -KILL -f swiftgram-bazel-root || true
    fi
    continue
  fi
  used="$(swap_mb)"
  if (( $(date +%s) > deadline )); then
    stop_build "out of time"
  elif (( ${used:-0} > max_swap_mb )); then
    memory_report; stop_build "about to run out of memory"
  elif (( $(disk_mb) < min_disk_mb )); then
    memory_report; stop_build "about to run out of disk space"
  # Already there in the first minutes means it came from the saved files, so there's nothing new to save.
  elif [[ "$phase" == main ]] && (( $(date +%s) - begun > ${SAVE_AFTER:-900} )) && main_app_done; then
    sleep "$(( tick * 3 ))"  # let Bazel finish copying it to the cache
    stop_build "main app code done"
  fi
done
status=0
wait "$build" || status=$?
sleep 1
kill "$progress" 2>/dev/null || true
pkill -f "tail -f $log" || true
memory_report

if (( status == 0 )); then
  cp bazel-bin/Telegram/Swiftgram.ipa "$RUNNER_TEMP/Swiftgram.ipa"
  ls -l "$RUNNER_TEMP/Swiftgram.ipa"
  echo "finished=true" >> "$GITHUB_OUTPUT"
  exit 0
fi
echo "finished=false" >> "$GITHUB_OUTPUT"
if [[ -e "$why" && "$(cat "$why")" == "main app code done" ]]; then
  echo "The main app code is compiled. Saving it before going on."
  exit 0
fi
if [[ -e "$why" ]]; then
  echo "::error title=Compile::Stopped: $(cat "$why"). Run it again to carry on from the saved files."
fi
echo "== Errors"
grep -E 'error:|ERROR:|FAILED' "$log" | sort -u | cut -c1-600 | head -200 || true
echo "== Compiler crashes"
grep -nE '^ *[0-9]+\.[[:space:]]|Stack dump|Fatal error|SIL verification|Assertion|Begin Error|End Error' "$log" \
  | grep -v 'Program arguments' | cut -c1-600 | head -60 || true
echo "== End of the log"
tail -60 "$log" | cut -c1-2000
exit "$status"

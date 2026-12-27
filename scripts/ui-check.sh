#!/bin/zsh
# Builds a debug app and lets it test itself with synthetic pen input (see Harness.swift).
# Independent parts run side by side, each as an app of its own with separate preferences.
# Usage: scripts/ui-check.sh <output folder> [parts]
#   clips fixed sketch pages pictures files upgrade restart   what the app can do
#   maths straighten                                          shapes, graphs, symbols and shortcuts
#   moving                                                    dragging files in the library, and its width
#   folders                                                   the first start, and workspaces in other folders
#   menus buttons                                             everything that can be clicked, by clicking it
#   saving surprises stuck steady crash                       nothing gets lost, whatever happens
#   memory session                                            nothing stays behind in memory
#   speed                                                     timings
set -u
cd "${0:A:h}/.."
out=${1:?output folder}
shift
parts=($@)
[[ ${#parts} == 0 ]] && parts=(clips fixed sketch pages pictures files upgrade restart maths straighten moving folders menus buttons saving surprises stuck steady crash memory session speed)
root=$PWD
mkdir -p $out
out=${out:A}
scripts/build-app.sh debug 2>&1 | grep -E "error|Built"
[[ ${pipestatus[1]} == 0 ]] || exit 1

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Runs one copy of the app until it quits, for at most a minute and a half.
launch() {  # part, mode
  FOOLSCAP_HARNESS=$out/$1 FOOLSCAP_HARNESS_MODE=$2 FOOLSCAP_FIXTURE=$root/Tests/FoolscapCoreTests/Fixtures/version1.sketchapp \
    $out/$1/Foolscap-$1.app/Contents/MacOS/Foolscap >>$out/$1/app.log 2>&1 &
  local app=$!
  for _ in {1..360}; do kill -0 $app 2>/dev/null || break; sleep 0.25; done
  kill $app 2>/dev/null && echo "$2 timed out" >>$out/$1/app.log
  wait $app 2>/dev/null
}

# Kills the app again and again while it saves without a pause. Each start looks at what is there.
crash() {  # part
  local end=$(( SECONDS + 30 )) last=$(( SECONDS + 90 )) n=0 log=$out/$1/saved.txt before app
  rm -rf $out/$1/Library $log $out/$1/findings.txt
  # Longer on a busy computer, where a few rounds say nothing yet.
  while (( SECONDS < end || (n < 8 && SECONDS < last) )); do
    touch $log; before=$(wc -l < $log)
    FOOLSCAP_HARNESS=$out/$1 FOOLSCAP_HARNESS_MODE=victim $out/$1/Foolscap-$1.app/Contents/MacOS/Foolscap >>$out/$1/app.log 2>&1 &
    app=$!
    for _ in {1..100}; do (( $(wc -l < $log) > before )) && break; sleep 0.05; done
    sleep $(( (RANDOM % 1000) / 2500.0 ))
    kill -9 $app
    wait $app 2>/dev/null
    n=$(( n + 1 ))
  done
  local good=$(grep -c "^ok" $out/$1/findings.txt)
  { grep LOST $out/$1/findings.txt
    if (( good > 5 && good == n - 1 )); then echo "ok    killed $n times during $(( $(wc -l < $log) )) saves, nothing lost"; echo "ALL PASSED"
    else echo "FAIL  killed $n times, $good times everything was there"; fi } > $out/$1/report.txt
}

check() {  # part
  local app=$out/$1/Foolscap-$1.app
  mkdir -p $out/$1
  rm -rf $app $out/$1/report.txt $out/$1/app.log
  cp -Rc build/debug/Foolscap.app $app
  plutil -replace CFBundleIdentifier -string local.foolscap.check.$1 $app/Contents/Info.plist
  codesign --force --sign - $app 2>/dev/null
  case $1 in
    upgrade) launch $1 draft; launch $1 upgrade ;;
    restart) launch $1 quit; launch $1 reopen ;;
    crash) crash $1 ;;
    *) launch $1 $1 ;;
  esac
  $lsregister -u $app
  rm -rf $app "$HOME/Library/Saved Application State/local.foolscap.check.$1.savedState"
  defaults delete local.foolscap.check.$1 2>/dev/null
}

# Half of them at a time, so that they don't get in each other's way.
running=0
for part in $parts; do
  [[ $part == speed ]] && continue
  check $part &
  running=$(( running + 1 ))
  (( running % 8 == 0 )) && wait
done
wait
# Timings only mean something with the computer to itself.
[[ ${parts[(Ie)speed]} != 0 ]] && check speed

passed=0
for part in $parts; do
  echo "== $part"
  if [[ -f $out/$part/report.txt ]]; then cat $out/$part/report.txt; echo; else echo "NO REPORT"; tail -5 $out/$part/app.log; fi
  grep -q "ALL PASSED" $out/$part/report.txt 2>/dev/null || passed=1
done
exit $passed

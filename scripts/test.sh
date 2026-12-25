#!/bin/zsh
# Builds the tests once, then runs every suite side by side.
# Usage: scripts/test.sh [suites]
#
# Works with only the Command Line Tools installed: Swift Testing lives outside their default search
# paths there, and without these flags `swift test` reports success while running nothing.
set -u
cd "${0:A:h}/.."

suites=($@)
[[ $# == 0 ]] && suites=($(grep -hoE '@Suite.* struct [A-Za-z0-9]+' Tests/FoolscapCoreTests/*.swift | awk '{ print $NF }'))

dev=$(xcode-select -p)
frameworks=$dev/Library/Developer/Frameworks
flags=()
if [[ -d $frameworks/Testing.framework ]]; then
  flags=(-Xswiftc -F -Xswiftc $frameworks -Xlinker -F -Xlinker $frameworks
         -Xlinker -rpath -Xlinker $frameworks -Xlinker -rpath -Xlinker $dev/Library/Developer/usr/lib)
fi
helper=$dev/usr/libexec/swift/pm/swiftpm-testing-helper
# With all of Xcode, it just works.
if [[ ! -x $helper ]]; then exec swift test --filter "${(j:|:)suites}"; fi

scratch=.build/tests
swift build --product FoolscapPackageTests --scratch-path $scratch $flags 2>&1 | grep -E "error|warning: var|Build complete"
[[ ${pipestatus[1]} == 0 ]] || exit 1
bundle=$PWD/$scratch/debug/FoolscapPackageTests.xctest/Contents/MacOS/FoolscapPackageTests

logs=$(mktemp -d)
for suite in $suites; do
  $helper --test-bundle-path $bundle --filter $suite $bundle --testing-library swift-testing >$logs/$suite 2>&1 &
done
wait

failed=0
for suite in $suites; do
  if grep -qE "Test run with [1-9][0-9]* tests? .*passed" $logs/$suite; then
    print "ok    $suite  $(grep -oE 'Test run with .*' $logs/$suite)"
  else
    failed=1
    print "FAIL  $suite"
    cat $logs/$suite
  fi
done
rm -rf $logs
exit $failed

#!/usr/bin/env bash
# The checks every change must pass on a Mac before merging: make check
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
DERIVED_DATA="build/CheckDerivedData"

xcodebuild \
  -project JustaUsageBar.xcodeproj \
  -scheme JustaUsageBar \
  -configuration Debug \
  -derivedDataPath "$DERIVED_DATA" \
  -quiet \
  CODE_SIGNING_ALLOWED=NO \
  build

app="$DERIVED_DATA/Build/Products/Debug/Usagebar.app"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSMultipleInstancesProhibited' "$app/Contents/Info.plist")" = "true"
test -f "$app/Contents/Resources/install_update_and_relaunch.sh"
test ! -e Casks/justausagebar.rb
ruby -c Casks/usagebar.rb
ruby -rjson -e 'abort unless JSON.parse(File.read("cask_renames.json")) == {"justausagebar" => "usagebar"}'

./script/test_performance.sh
echo "All checks passed."

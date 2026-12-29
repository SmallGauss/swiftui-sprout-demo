#!/bin/bash
# Keep the bundled Xcode project untouched. Both builds use this same fresh copy.
set -euo pipefail
mkdir ci-output
out="$PWD/ci-output"
src="$RUNNER_TEMP/SproutSource"
log="$out/generate.log"
trap 'rc=$?; if (( rc != 0 )); then tail -35 "$log" > "$out/errors.txt"; fi' EXIT
{
  mkdir "$src"
  cp -R project.yml Sprout SproutTests SproutUITests Resources ThirdParty "$src/"
  cd "$RUNNER_TEMP"
  curl -fsSL --retry 2 --max-time 50 https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o xcodegen.zip
  echo '85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  xcodegen.zip' | shasum -a 256 -c -
  unzip -q xcodegen.zip
  cd "$src"
  "$RUNNER_TEMP/xcodegen/bin/xcodegen" --version
  "$RUNNER_TEMP/xcodegen/bin/xcodegen" generate --spec project.yml
  test -s Sprout.xcodeproj/project.pbxproj
  test -s Sprout.xcodeproj/xcshareddata/xcschemes/Sprout.xcscheme
  echo "SPROUT_PROJECT=$src/Sprout.xcodeproj" >> "$GITHUB_ENV"
} 2>&1 | tee "$log"

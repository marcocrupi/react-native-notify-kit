#!/usr/bin/env bash
#
# Builds the repository's root Package.swift the way a Notification Service
# Extension consumes it. macOS with Xcode only. Nothing is signed and nothing is
# written to the repository: the package is staged from Git's view of the
# working tree (tracked plus untracked, not ignored files), like a release tag.
#
#   bash scripts/test-ios-spm-nse.sh
#
# Environment:
#   NOTIFYKIT_SPM_EVIDENCE    keep logs and build products in this new or empty
#                             directory (default: a temporary directory removed
#                             on success)
#   NOTIFYKIT_SPM_TAG         version tagged in the disposable Git repository
#                             (default 10.10.4, a simulated release)
#   NOTIFYKIT_XCODEPROJ_RUBY  Ruby that can `require 'xcodeproj'`

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
FIXTURE_RB="$SCRIPT_DIR/lib/spm-nse-fixture.rb"
SIMULATED_TAG="${NOTIFYKIT_SPM_TAG:-10.10.4}"
NSE_DEFINE="NOTIFYKIT_SPM_NSE"

if [ -n "${NOTIFYKIT_SPM_EVIDENCE:-}" ]; then
  OUT="$NOTIFYKIT_SPM_EVIDENCE"
  if [ -n "$(ls -A "$OUT" 2> /dev/null)" ]; then
    echo "[spm-nse] NOTIFYKIT_SPM_EVIDENCE must be a new or empty directory: $OUT" >&2
    exit 2
  fi
  mkdir -p "$OUT"
  KEEP=1
else
  OUT="$(mktemp -d "${TMPDIR:-/tmp}/notifykit-spm-nse.XXXXXX")"
  KEEP=0
fi
OUT="$(cd "$OUT" && pwd -P)"
SUMMARY="$OUT/summary.txt"
: > "$SUMMARY"

finish() {
  local status=$?
  if [ "$status" -ne 0 ] || [ "$KEEP" -eq 1 ]; then
    echo "[spm-nse] evidence: $OUT" >&2
  else
    rm -rf "$OUT"
  fi
  exit "$status"
}
trap finish EXIT

pass() {
  echo "PASS $*" | tee -a "$SUMMARY"
}

fail() {
  echo "FAIL $*" | tee -a "$SUMMARY" >&2
  exit 1
}

find_xcodeproj_ruby() {
  local candidate
  for candidate in "${NOTIFYKIT_XCODEPROJ_RUBY:-}" ruby; do
    if [ -n "$candidate" ] && "$candidate" -e "require 'xcodeproj'" > /dev/null 2>&1; then
      RUBY_CMD=("$candidate")
      return
    fi
  done
  # Homebrew's CocoaPods keeps xcodeproj in its own GEM_HOME behind a wrapper.
  local wrapper gem_home pod_bin ruby_bin
  wrapper="$(command -v pod || true)"
  if [ -n "$wrapper" ]; then
    gem_home="$(sed -n 's/^GEM_HOME="\([^"]*\)".*/\1/p' "$wrapper" | head -1)"
    pod_bin="$(sed -n 's/.*exec "\([^"]*\)".*/\1/p' "$wrapper" | head -1)"
    if [ -n "$gem_home" ] && [ -f "$pod_bin" ]; then
      ruby_bin="$(head -1 "$pod_bin" | sed 's/^#!//')"
      if GEM_HOME="$gem_home" "$ruby_bin" -e "require 'xcodeproj'" > /dev/null 2>&1; then
        RUBY_CMD=(env "GEM_HOME=$gem_home" "$ruby_bin")
        return
      fi
    fi
  fi
  fail "prerequisites: no Ruby can load the xcodeproj gem (set NOTIFYKIT_XCODEPROJ_RUBY)"
}

# Copies the package inputs as a Git tag would contain them.
stage_package() {
  local destination="$1"
  mkdir -p "$destination"
  (cd "$REPO_ROOT" &&
    git ls-files -z -co --exclude-standard -- Package.swift ios packages/react-native/ios |
    tar --null -T - -cf -) | tar -xf - -C "$destination"
}

xcb() {
  local log="$1"
  shift
  if ! xcodebuild "$@" > "$log" 2>&1; then
    grep -E "error:|BUILD FAILED" "$log" | head -40 >&2 || true
    return 1
  fi
  if grep -q "not safe for use in application extensions" "$log"; then
    grep "not safe for use in application extensions" "$log" >&2
    return 1
  fi
}

count_defined() {
  nm -U "$1" 2> /dev/null | awk -v symbol="$2" '$NF == symbol { count++ } END { print count + 0 }'
}

# One NotifeeCore and one helper in the extension, no React Native in it, and
# none of NotifyKit in the host app that does not link the package.
check_products() {
  local products="$1" label="$2" archs="$3" log="$4"
  local appex="$products/Host.app/PlugIns/NotifyKitNSE.appex"
  local binary="$appex/NotifyKitNSE"
  [ -f "$binary" ] || fail "$label: $binary is missing"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$appex/Info.plist")" = \
    "com.apple.usernotifications.service" ] || fail "$label: the appex is not a Notification Service Extension"
  local arch
  for arch in $archs; do
    lipo "$binary" -verify_arch "$arch" || fail "$label: the appex lacks $arch"
  done
  local symbol count
  for symbol in '_OBJC_CLASS_$_NotifeeCore' '_OBJC_CLASS_$_NotifeeCoreExtensionHelper' \
    '_OBJC_CLASS_$_NotifeeExtensionHelper'; do
    count="$(count_defined "$binary" "$symbol")"
    [ "$count" = 1 ] || fail "$label: $symbol is defined $count times in the appex"
  done
  if nm "$binary" | grep -E 'NotifeeApiModule|_OBJC_CLASS_\$_RCT|__ZN8facebook5react' > /dev/null; then
    fail "$label: the appex contains React Native bridge symbols"
  fi
  if otool -L "$binary" | tail -n +2 | grep -Ei 'React|RNNotifee|Notifee|hermes|Pods' > /dev/null; then
    fail "$label: the appex loads a non-system library: $(otool -L "$binary" | tail -n +2 | tr -s ' ' | tr '\n' ';')"
  fi
  # No `grep -q`: it exits at the first match, nm then dies of SIGPIPE, and
  # pipefail turns the match into a false condition. The appex is the control.
  nm "$binary" 2> /dev/null | grep 'Notifee' > /dev/null ||
    fail "$label: control: the NotifyKit symbol check finds nothing in the appex"
  [ -f "$products/Host.app/Host" ] || fail "$label: the host app binary is missing"
  if nm "$products/Host.app/Host" 2> /dev/null | grep 'Notifee' > /dev/null; then
    fail "$label: the host app contains NotifyKit symbols although it does not link the package"
  fi
  if grep -E "warning: .*(NotifeeCore|NotifeeExtensionHelper|RNNotifeeCore|NotifyKitNSE)" "$log" > /dev/null; then
    grep -E "warning: .*(NotifeeCore|NotifeeExtensionHelper|RNNotifeeCore|NotifyKitNSE)" "$log" | sort -u >&2
    fail "$label: the build warns about NotifyKit or the extension (log: $log)"
  fi
  pass "$label: appex links one NotifeeCore and the helper, no React Native, host has no NotifyKit ($archs)"
}

build_fixture() {
  local project_dir="$1" label="$2" configuration="$3" destination="$4" archs="$5"
  local derived="$OUT/derived/$label"
  local log="$OUT/logs/$label.log"
  xcb "$log" -project "$project_dir/Host.xcodeproj" -scheme Host -configuration "$configuration" \
    -destination "$destination" -derivedDataPath "$derived" \
    -clonedSourcePackagesDirPath "$OUT/source-packages/$(basename "$project_dir")" \
    CODE_SIGNING_ALLOWED=NO build || fail "$label: build failed (log: $log)"
  local platform=iphoneos
  case "$destination" in *Simulator*) platform=iphonesimulator ;; esac
  check_products "$derived/Build/Products/$configuration-$platform" "$label" "$archs" "$log"
}

mkdir -p "$OUT/logs"
command -v xcodebuild > /dev/null || fail "prerequisites: xcodebuild is required"
find_xcodeproj_ruby
xcodebuild -version | tr '\n' ' ' | sed 's/ *$/\n/' > "$OUT/xcode-version.txt"
pass "prerequisites: $(cat "$OUT/xcode-version.txt")"

PACKAGE="$OUT/package"
stage_package "$PACKAGE"

# 1. Manifest: RNNotifeeCore is the only product; NotifeeCore stays an internal
#    target; the module import switch is defined for the helper target only.
swift package dump-package --package-path "$PACKAGE" --scratch-path "$OUT/swiftpm-scratch" \
  > "$OUT/manifest.json" 2> "$OUT/logs/dump-package.log" || fail "manifest: dump-package failed"
python3 - "$OUT/manifest.json" "$NSE_DEFINE" << 'PY' || fail "manifest: unexpected products or settings"
import json
import sys

manifest = json.load(open(sys.argv[1]))
define = sys.argv[2]
products = [product["name"] for product in manifest["products"]]
assert products == ["RNNotifeeCore"], products
targets = {target["name"]: target for target in manifest["targets"]}
assert sorted(targets) == ["NotifeeCore", "RNNotifeeCore"], sorted(targets)
assert json.dumps(targets["RNNotifeeCore"]["dependencies"]).count('"NotifeeCore"') == 1
assert define in json.dumps(targets["RNNotifeeCore"].get("settings", []))
assert define not in json.dumps(targets["NotifeeCore"].get("settings", []))
platforms = {p["platformName"]: p["version"] for p in manifest["platforms"]}
assert platforms == {"ios": "15.1"}, platforms
PY
pass "manifest: products [RNNotifeeCore]; targets NotifeeCore, RNNotifeeCore; $NSE_DEFINE on RNNotifeeCore only; iOS 15.1"

# 2. The package builds for the simulator and for arm64 devices. The scheme name
#    depends on the Xcode version (Xcode 27 names the single-product package's
#    scheme after the package), so take it from `xcodebuild -list`.
SCHEME="$(cd "$PACKAGE" && xcodebuild -list -json 2> "$OUT/logs/list.log" | python3 -c '
import json
import sys

schemes = json.load(sys.stdin)["workspace"]["schemes"]
for name in ("NotifyKit-Package", "NotifyKit", "RNNotifeeCore"):
    if name in schemes:
        print(name)
        break
else:
    sys.exit("no package scheme among %s" % schemes)
')" || fail "package: no package scheme (log: $OUT/logs/list.log)"
for destination in "generic/platform=iOS Simulator" "generic/platform=iOS"; do
  label="package-$(echo "$destination" | tr -cd '[:alnum:]')"
  (cd "$PACKAGE" && xcb "$OUT/logs/$label.log" -scheme "$SCHEME" -destination "$destination" \
    -derivedDataPath "$OUT/derived/$label" CODE_SIGNING_ALLOWED=NO build) ||
    fail "$label: build failed (log: $OUT/logs/$label.log)"
  pass "$label: RNNotifeeCore builds for $destination"
done

# 3. React Native's `spm scaffold` compiles the helper and the core in one
#    target, where SWIFT_PACKAGE is defined but no NotifeeCore module exists.
#    The same layout without SPM is what CocoaPods compiles.
SHAPE="$OUT/rn-scaffold-shape"
mkdir -p "$SHAPE/ios/RNNotifee" "$SHAPE/ios/NotifeeCore"
cp "$REPO_ROOT"/packages/react-native/ios/RNNotifee/NotifeeExtensionHelper.[hm] "$SHAPE/ios/RNNotifee/"
cp "$REPO_ROOT"/ios/NotifeeCore/*.[hm] "$SHAPE/ios/NotifeeCore/"
cat > "$SHAPE/Package.swift" << 'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "RNNotifee",
  platforms: [.iOS("15.1")],
  products: [.library(name: "RNNotifee", targets: ["RNNotifee"])],
  targets: [
    .target(
      name: "RNNotifee",
      path: ".",
      sources: ["ios/RNNotifee/NotifeeExtensionHelper.m", "ios/NotifeeCore"],
      publicHeadersPath: "ios/RNNotifee",
      linkerSettings: [
        .linkedFramework("UIKit"), .linkedFramework("UserNotifications"), .linkedFramework("Intents"),
      ]
    )
  ]
)
SWIFT
(cd "$SHAPE" && xcb "$OUT/logs/rn-scaffold-shape.log" -scheme RNNotifee \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$OUT/derived/rn-scaffold-shape" \
  CODE_SIGNING_ALLOWED=NO build) ||
  fail "rn-scaffold-shape: the helper does not build when the core shares its SPM target (log: $OUT/logs/rn-scaffold-shape.log)"
pass "rn-scaffold-shape: helper and core build in one SPM target (SWIFT_PACKAGE without a NotifeeCore module)"
SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios15.1-simulator -isysroot "$SIM_SDK" \
  -fsyntax-only -fobjc-arc -fmodules -Werror "$SHAPE/ios/RNNotifee/NotifeeExtensionHelper.m" \
  > "$OUT/logs/pods-shape.log" 2>&1 || fail "pods-shape: the helper's relative core import does not compile"
pass "pods-shape: helper compiles with the relative core import used by CocoaPods"

# 4. App extension API safety. Xcode compiles package targets without
#    -fapplication-extension (CocoaPods sets it for extension pods), so compile
#    the core and the helper with it here. The control proves the flag rejects
#    an extension-unavailable API with this toolchain.
for sdk in iphoneos iphonesimulator; do
  target=arm64-apple-ios15.1
  [ "$sdk" = iphonesimulator ] && target=arm64-apple-ios15.1-simulator
  appext=(xcrun --sdk "$sdk" clang -target "$target" -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)"
    -fsyntax-only -fobjc-arc -fmodules -fapplication-extension)
  printf '#import <UIKit/UIKit.h>\nvoid control(void) { (void)[UIApplication sharedApplication]; }\n' \
    > "$OUT/appext-control.m"
  if "${appext[@]}" "$OUT/appext-control.m" > "$OUT/logs/appext-control-$sdk.log" 2>&1; then
    fail "appext-$sdk: -fapplication-extension accepted UIApplication.sharedApplication"
  fi
  for source in "$PACKAGE"/ios/NotifeeCore/*.m "$SHAPE/ios/RNNotifee/NotifeeExtensionHelper.m"; do
    "${appext[@]}" -I "$PACKAGE/ios/NotifeeCore" "$source" >> "$OUT/logs/appext-$sdk.log" 2>&1 ||
      fail "appext-$sdk: $(basename "$source") uses an API unavailable to app extensions (log: $OUT/logs/appext-$sdk.log)"
  done
  pass "appext-$sdk: core and helper compile with -fapplication-extension (control rejected)"
done

# 5. Real Swift and Objective-C extensions embedded in an app, linked from a
#    local package reference.
for language in swift objc; do
  project_dir="$OUT/fixture-local-$language"
  relative="$(python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$PACKAGE" "$project_dir")"
  "${RUBY_CMD[@]}" "$FIXTURE_RB" create "$project_dir" "$language" local "$relative" ||
    fail "fixture-$language: project generation failed"
  build_fixture "$project_dir" "nse-$language-debug-simulator" Debug "generic/platform=iOS Simulator" "arm64"
  build_fixture "$project_dir" "nse-$language-release-device" Release "generic/platform=iOS" "arm64"
done

# 6. Resolution from Git tags. A disposable repository tags a commit without
#    the manifest (like v10.10.3, the last release before it) and the candidate
#    as a simulated release; the extension pins the exact version.
GIT_REPO="$OUT/git/react-native-notify-kit"
mkdir -p "$GIT_REPO"
git_fixture() {
  git -C "$GIT_REPO" -c user.name="SPM Test" -c user.email="spm-test@example.invalid" \
    -c commit.gpgsign=false -c tag.gpgsign=false "$@"
}
git_fixture init -q -b main
# Without the Xcode and SwiftPM state that the builds above left in the package.
(cd "$PACKAGE" && tar --exclude ./Package.swift --exclude ./.swiftpm --exclude ./.build -cf - .) |
  tar -xf - -C "$GIT_REPO"
git_fixture add -A
git_fixture commit -q -m "release without a Swift package manifest"
git_fixture tag v10.10.3
cp "$PACKAGE/Package.swift" "$GIT_REPO/Package.swift"
git_fixture add -A
git_fixture commit -q -m "candidate"
git_fixture tag "v$SIMULATED_TAG"
TAG_COMMIT="$(git_fixture rev-parse "v$SIMULATED_TAG^{commit}")"

CONSUMER="$OUT/consumer-v10.10.3"
mkdir -p "$CONSUMER/Sources/Consumer"
echo 'import RNNotifeeCore' > "$CONSUMER/Sources/Consumer/Consumer.swift"
cat > "$CONSUMER/Package.swift" << SWIFT
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "Consumer",
  platforms: [.iOS("15.1")],
  dependencies: [.package(url: "file://$GIT_REPO", exact: "10.10.3")],
  targets: [
    .target(name: "Consumer", dependencies: [.product(name: "RNNotifeeCore", package: "react-native-notify-kit")])
  ]
)
SWIFT
if swift package resolve --package-path "$CONSUMER" --scratch-path "$OUT/swiftpm-consumer" \
  > "$OUT/logs/resolve-v10.10.3.log" 2>&1; then
  fail "git-tag: a tag without Package.swift resolved"
fi
grep -q "Package.swift" "$OUT/logs/resolve-v10.10.3.log" ||
  fail "git-tag: 10.10.3 failed for a reason other than the missing manifest (log: $OUT/logs/resolve-v10.10.3.log)"
pass "git-tag: exact 10.10.3 (no manifest) does not resolve"

project_dir="$OUT/fixture-git-swift"
"${RUBY_CMD[@]}" "$FIXTURE_RB" create "$project_dir" swift remote "file://$GIT_REPO" "$SIMULATED_TAG" ||
  fail "fixture-git: project generation failed"
xcb "$OUT/logs/resolve-git.log" -resolvePackageDependencies -project "$project_dir/Host.xcodeproj" \
  -scheme Host -clonedSourcePackagesDirPath "$OUT/source-packages/fixture-git-swift" ||
  fail "git-tag: exact $SIMULATED_TAG did not resolve (log: $OUT/logs/resolve-git.log)"
RESOLVED="$project_dir/Host.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
python3 - "$RESOLVED" "$SIMULATED_TAG" "$TAG_COMMIT" << 'PY' || fail "git-tag: Package.resolved does not pin the tag"
import json
import sys

pins = json.load(open(sys.argv[1]))["pins"]
assert len(pins) == 1, pins
state = pins[0]["state"]
assert pins[0]["identity"] == "react-native-notify-kit", pins[0]
assert state["version"] == sys.argv[2] and state["revision"] == sys.argv[3], state
PY
pass "git-tag: exact $SIMULATED_TAG resolves to $TAG_COMMIT and is pinned in Package.resolved"
build_fixture "$project_dir" "nse-swift-git-tag-device" Release "generic/platform=iOS" "arm64"

echo "[spm-nse] all checks passed"

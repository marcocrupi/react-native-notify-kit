#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
{
  cat scripts/fixtures/SmokeLifecycle.swift
  sed '/^import /d; /^@objc(SmokeMessaging)/,$d' apps/smoke/ios/NotifeeExample/SmokeMessaging.swift
  sed '/^import /d; /^@main$/d' apps/smoke/ios/NotifeeExample/AppDelegate.swift
  cat scripts/fixtures/SmokeChecks.swift
} > "$build/main.swift"
xcrun swiftc "$build/main.swift" -o "$build/test"
result=0
for launch in ordinary background; do
  for entry in icon url; do
    echo "$launch $entry"
    "$build/test" "$launch" "$entry" || result=1
  done
done
for config in Debug Release; do
  {
    cat scripts/fixtures/SmokeLifecycle.swift
    sed '/^import /d; /^@objc(SmokeMessaging)/,$d' apps/smoke/ios/NotifeeExample/SmokeMessaging.swift
    cat scripts/fixtures/SmokeFetchChecks.swift
  } > "$build/main.swift"
  if [[ "$config" == Debug ]]; then flags=(-D DEBUG); else flags=(-O); fi
  echo "$config"
  xcrun swiftc "${flags[@]}" "$build/main.swift" -o "$build/test"
  "$build/test" || result=1
done
exit "$result"

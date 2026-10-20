#!/usr/bin/env bash
# reinstall.sh — parse any new books, build Vellum, and install it on the
# connected iPhone. No Xcode UI, no debugger. Run it from anywhere:  ./reinstall.sh
set -euo pipefail

# Resolve paths relative to this script, so it works from any directory.
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$REPO/Vellum"
APP_REL="build_device/Build/Products/Debug-iphoneos/Vellum.app"

# uv / homebrew aren't always on a login shell's PATH.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$PATH"

# ── 1. Parse any new PDF/EPUB files dropped in data/raw ──────────────────────
if find "$REPO/data/raw" -maxdepth 1 \( -iname '*.pdf' -o -iname '*.epub' \) 2>/dev/null | grep -q .; then
  if command -v uv >/dev/null 2>&1; then
    echo "📖  Parsing new books in data/raw…"
    ( cd "$REPO" && uv run parse.py )
  else
    echo "⚠️  Books in data/raw but 'uv' not found — skipping parse."
  fi
fi

cd "$PROJ"

# ── 2. Find a usable iPhone ──────────────────────────────────────────────────
echo "🔎  Finding a connected iPhone…"
DEVICE_ID="$(xcrun devicectl list devices 2>/dev/null \
  | grep -iE 'iphone' | grep -ivE 'unavailable' \
  | grep -oE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' \
  | head -1 || true)"

if [ -z "${DEVICE_ID}" ]; then
  echo "❌  No available iPhone found."
  echo "    Plug it in, unlock it, keep it awake — then run ./reinstall.sh again."
  echo "    Devices seen:"
  xcrun devicectl list devices 2>/dev/null | grep -iE 'iphone' || echo "    (none)"
  exit 1
fi
echo "    device: $DEVICE_ID"

# ── 3. Build (compile + sign) ────────────────────────────────────────────────
# Free Apple-ID provisioning profiles expire after 7 days. When yours rolls over,
# Xcode mints a new profile but the cached DerivedData still pins the old one as a
# required input ("Build input file cannot be found: …/*.mobileprovision"). So on a
# build failure, wipe the cache once and rebuild from clean — that re-signs fresh.
build() {
  xcodebuild -project Vellum.xcodeproj -scheme Vellum -configuration Debug \
    -destination 'generic/platform=iOS' -derivedDataPath build_device \
    -allowProvisioningUpdates build > /tmp/vellum_build.log 2>&1
}

echo "🔨  Building… (a minute or so)"
if ! build; then
  if grep -q 'mobileprovision' /tmp/vellum_build.log; then
    echo "    ↻ stale provisioning profile — clearing build cache and re-signing…"
    rm -rf build_device
    build || { echo "❌  Build failed:"; \
               grep -iE 'error:' /tmp/vellum_build.log | head -20 || tail -20 /tmp/vellum_build.log; \
               exit 1; }
  else
    echo "❌  Build failed:"
    grep -iE 'error:' /tmp/vellum_build.log | head -20 || tail -20 /tmp/vellum_build.log
    exit 1
  fi
fi
echo "    ✓ build succeeded"

# ── 4. Install ───────────────────────────────────────────────────────────────
echo "📲  Installing onto the phone…"
xcrun devicectl device install app --device "$DEVICE_ID" "$APP_REL"

echo "✅  Done — tap Vellum on your home screen."
echo "    (First run after a fresh install may show 'Untrusted Developer':"
echo "     Settings → General → VPN & Device Management → your Apple ID → Trust.)"

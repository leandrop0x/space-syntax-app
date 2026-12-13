#!/usr/bin/env bash
# Build, verify, and package SpaceSyntaxApp natively for Linux (Omarchy / Arch,
# Ubuntu / Debian, Fedora, etc. — both x86_64 and aarch64).
#
# Usage:
#   ./tools/build-linux.sh              # Build, test, and create portable tar.gz
#   ./tools/build-linux.sh --install    # Also install into ~/.local (Walker / GNOME launcher + ~/.local/bin/spacesyntaxapp)
#   ./tools/build-linux.sh --skip-tests # Skip Flutter widget tests (Rust tests + FFI gates still run)
#
# Output:
#   dist/linux/SpaceSyntaxApp-<build>-linux-<arch>.tar.gz
#   dist/linux/SpaceSyntaxApp-<build>-linux-<arch>.tar.gz.sha256

set -euo pipefail

INSTALL_LOCAL=0
SKIP_FLUTTER_TESTS=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_LOCAL=1 ;;
    --skip-tests) SKIP_FLUTTER_TESTS=1 ;;
    *) echo "Unknown option: $arg (supported: --install, --skip-tests)" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

# Ensure ~/.cargo/bin and common Flutter install locations are on PATH
export PATH="$HOME/.cargo/bin:$HOME/dev/flutter/bin:$HOME/flutter/bin:/opt/flutter/bin:$PATH"

print_distro_hint() {
  echo ""
  echo "Missing Linux build prerequisites: $*"
  if command -v pacman >/dev/null 2>&1; then
    echo "On Omarchy / Arch Linux, install prerequisites with:"
    echo "  sudo pacman -S --needed base-devel clang cmake ninja pkgconf gtk3 xz unzip curl git rustup"
  elif command -v apt-get >/dev/null 2>&1; then
    echo "On Ubuntu / Debian, install prerequisites with:"
    echo "  sudo apt-get update && sudo apt-get install -y build-essential clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev unzip curl git"
  fi
  echo ""
  echo "Also ensure Rust ('curl --proto =https --tlsv1.2 -sSf https://sh.rustup.rs | sh') and Flutter ('flutter doctor') are installed."
}

echo "== 0/5  Checking Linux desktop toolchain prerequisites"
MISSING=()
for bin in cargo rustc clang++ cmake ninja pkg-config flutter; do
  command -v "$bin" >/dev/null 2>&1 || MISSING+=("$bin")
done
if command -v pkg-config >/dev/null 2>&1; then
  pkg-config --exists gtk+-3.0 || MISSING+=("gtk+-3.0 (GTK3 headers)")
fi
if [ "${#MISSING[@]}" -gt 0 ]; then
  print_distro_hint "${MISSING[*]}"
  exit 1
fi

RAW_ARCH="$(uname -m)"
case "$RAW_ARCH" in
  x86_64|amd64) ARCH="x64"; BUNDLE_ARCH="x64" ;;
  aarch64|arm64) ARCH="arm64"; BUNDLE_ARCH="arm64" ;;
  *) echo "Unsupported CPU architecture: $RAW_ARCH" >&2; exit 1 ;;
esac
echo "   host: $(uname -s) $RAW_ARCH ($ARCH)"

echo "== 1/5  Rust engine & FFI tests (release)"
cd "$ROOT/core"
cargo test --release -p ss-core -p ss-ffi

echo "== 2/5  Build libss_ffi.so + ss-cli (release)"
cargo build --release -p ss-ffi -p ss-cli
cd "$ROOT"

SO="$ROOT/core/target/release/libss_ffi.so"
CLI="$ROOT/core/target/release/ss-cli"
[ -f "$SO" ] || { echo "GATE FAILED: missing $SO" >&2; exit 1; }

echo "== 3/5  Ship gate: verify 9 exported ss_* FFI entry points in libss_ffi.so"
GATE=$(nm -gD "$SO" | grep -cE " T ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)$" || true)
if [ "$GATE" != "9" ]; then
  echo "GATE FAILED: expected 9 exported ss_* symbols in $SO, got $GATE" >&2
  nm -gD "$SO" | grep "ss_" || true
  exit 1
fi
echo "   gate (ELF $ARCH): $GATE/9 symbols present"

echo "== 4/5  Flutter analyze + test suite"
flutter config --enable-linux-desktop >/dev/null
cd "$ROOT/app"
flutter pub get
flutter analyze --no-fatal-infos
if [ "$SKIP_FLUTTER_TESTS" = "0" ]; then
  if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && command -v xvfb-run >/dev/null 2>&1; then
    xvfb-run -a flutter test --concurrency=2
  else
    flutter test --concurrency=2
  fi
else
  echo "   (--skip-tests specified: skipping Flutter widget tests)"
fi

echo "== 5/5  Flutter Linux release build + portable tarball"
VERSION_LINE=$(grep -E '^version:' pubspec.yaml | head -1 | awk '{print $2}')
BUILD_NAME="${VERSION_LINE%+*}"
BUILD_NUM="${VERSION_LINE#*+}"

OAUTH_DEFINES=()
if [ -n "${DRIVE_DESKTOP_CLIENT_SECRET:-}" ]; then
  OAUTH_DEFINES+=("--dart-define=DRIVE_DESKTOP_CLIENT_SECRET=$DRIVE_DESKTOP_CLIENT_SECRET")
fi
flutter build linux --release --build-name="$BUILD_NAME" --build-number="$BUILD_NUM" "${OAUTH_DEFINES[@]}"
cd "$ROOT"

BUNDLE_DIR="$ROOT/app/build/linux/$BUNDLE_ARCH/release/bundle"
[ -x "$BUNDLE_DIR/SpaceSyntaxApp" ] || { echo "GATE FAILED: missing $BUNDLE_DIR/SpaceSyntaxApp" >&2; exit 1; }

mkdir -p "$BUNDLE_DIR/lib" "$BUNDLE_DIR/data"
cp -f "$SO" "$BUNDLE_DIR/lib/libss_ffi.so"
[ -f "$CLI" ] && cp -f "$CLI" "$BUNDLE_DIR/ss-cli"
[ -f "$ROOT/app/linux/runner/app_icon.png" ] && cp -f "$ROOT/app/linux/runner/app_icon.png" "$BUNDLE_DIR/data/app_icon.png"

# Verify bundled libss_ffi.so inside the shipped bundle
BUNDLE_GATE=$(nm -gD "$BUNDLE_DIR/lib/libss_ffi.so" | grep -cE " T ss_(run_study|free_string|stage_load|stage_clean|stage_analyze|stage_analyze_chunk|stage_normalize|stage_free|route)$" || true)
[ "$BUNDLE_GATE" = "9" ] || { echo "GATE FAILED: bundled libss_ffi.so has $BUNDLE_GATE/9 symbols" >&2; exit 1; }

# Write one-command updater (fetches linux-latest.json, verifies sha256, installs)
cat > "$BUNDLE_DIR/update.sh" <<'UPD'
#!/usr/bin/env bash
set -euo pipefail

MANIFEST_URL="https://github.com/leandrop0x/ss-extracts/releases/download/linux-latest/linux-latest.json"
FORCE="${1:-}"

INSTALLED_BUILD=0
VER_JSON="$HOME/.local/opt/SpaceSyntaxApp/data/flutter_assets/version.json"
if [ -f "$VER_JSON" ]; then
  INSTALLED_BUILD=$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1])).get("build_number", 0)))' "$VER_JSON" 2>/dev/null || echo 0)
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Checking $MANIFEST_URL ..."
curl -fsSL "$MANIFEST_URL" -o "$TMP_DIR/linux-latest.json"

read -r REMOTE_BUILD SHORT_VER URL EXPECTED_SHA < <(python3 - "$TMP_DIR/linux-latest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
url = str(m["url"])
if not url.startswith("https://github.com/leandrop0x/ss-extracts/"):
    raise SystemExit(f"Untrusted download URL: {url}")
print(int(m["build"]), m.get("short", ""), url, m.get("sha256", ""))
PY
)

if [ "$FORCE" != "--force" ] && [ "$INSTALLED_BUILD" -ge "$REMOTE_BUILD" ]; then
  echo "SpaceSyntaxApp is already up to date (Build $INSTALLED_BUILD)."
  exit 0
fi

echo "Downloading SpaceSyntaxApp $SHORT_VER (Build $REMOTE_BUILD) ..."
curl -fL "$URL" -o "$TMP_DIR/release.tar.gz"

if [ -n "$EXPECTED_SHA" ]; then
  ACTUAL_SHA=$(sha256sum "$TMP_DIR/release.tar.gz" | awk '{print $1}')
  if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
    echo "ERROR: SHA-256 mismatch! Expected $EXPECTED_SHA, got $ACTUAL_SHA" >&2
    exit 1
  fi
  echo "Verified SHA-256: $ACTUAL_SHA"
fi

tar -xzf "$TMP_DIR/release.tar.gz" -C "$TMP_DIR"
EXTRACTED_INSTALL=$(find "$TMP_DIR" -maxdepth 2 -name install.sh | head -1)
if [ -z "$EXTRACTED_INSTALL" ]; then
  echo "ERROR: install.sh not found in archive" >&2
  exit 1
fi
bash "$EXTRACTED_INSTALL"
echo "Updated to SpaceSyntaxApp $SHORT_VER (Build $REMOTE_BUILD)."
UPD
chmod +x "$BUNDLE_DIR/update.sh"

# Write user-local desktop installer/uninstaller (works on Omarchy Walker & Ubuntu GNOME without sudo)
cat > "$BUNDLE_DIR/install.sh" <<'INST'
#!/usr/bin/env bash
set -euo pipefail
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST_OPT="$HOME/.local/opt/SpaceSyntaxApp"
DEST_BIN="$HOME/.local/bin"
DEST_APP="$HOME/.local/share/applications"
DEST_ICO="$HOME/.local/share/icons/hicolor/512x512/apps"

mkdir -p "$DEST_OPT" "$DEST_BIN" "$DEST_APP" "$DEST_ICO"
rm -rf "$DEST_OPT"/*
cp -a "$SRC_DIR"/. "$DEST_OPT"/

ln -sf "$DEST_OPT/SpaceSyntaxApp" "$DEST_BIN/spacesyntaxapp"
[ -x "$DEST_OPT/update.sh" ] && ln -sf "$DEST_OPT/update.sh" "$DEST_BIN/spacesyntaxapp-update"
[ -x "$DEST_OPT/ss-cli" ] && ln -sf "$DEST_OPT/ss-cli" "$DEST_BIN/ss-cli"
[ -f "$DEST_OPT/data/app_icon.png" ] && cp -f "$DEST_OPT/data/app_icon.png" "$DEST_ICO/dev.leandrop0x.foreground.png"

cat > "$DEST_APP/dev.leandrop0x.foreground.desktop" <<DESKTOP
[Desktop Entry]
Version=1.0
Type=Application
Name=SpaceSyntaxApp
GenericName=Space Syntax Urban Network Analysis
Comment=Angular segment analysis (NACH / NAIN) on OpenStreetMap street & pedestrian networks
Exec=$DEST_OPT/SpaceSyntaxApp
Icon=dev.leandrop0x.foreground
Terminal=false
Categories=Science;Geography;Education;Graphics;
StartupWMClass=dev.leandrop0x.foreground
Keywords=space syntax;urbanism;network;NACH;NAIN;GIS;
DESKTOP

chmod +x "$DEST_APP/dev.leandrop0x.foreground.desktop"
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DEST_APP" >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true

echo "Installed SpaceSyntaxApp to $DEST_OPT"
echo "  - App launcher entry : $DEST_APP/dev.leandrop0x.foreground.desktop (Walker / GNOME / Rofi)"
echo "  - CLI symlink        : $DEST_BIN/spacesyntaxapp"
echo "  - Updater command    : $DEST_BIN/spacesyntaxapp-update"
INST
chmod +x "$BUNDLE_DIR/install.sh"

cat > "$BUNDLE_DIR/uninstall.sh" <<'UNINST'
#!/usr/bin/env bash
set -euo pipefail
rm -rf "$HOME/.local/opt/SpaceSyntaxApp"
rm -f "$HOME/.local/bin/spacesyntaxapp" "$HOME/.local/bin/spacesyntaxapp-update" "$HOME/.local/bin/ss-cli"
rm -f "$HOME/.local/share/applications/dev.leandrop0x.foreground.desktop"
rm -f "$HOME/.local/share/icons/hicolor/512x512/apps/dev.leandrop0x.foreground.png"
echo "Uninstalled SpaceSyntaxApp from ~/.local"
UNINST
chmod +x "$BUNDLE_DIR/uninstall.sh"

OUT_DIR="$ROOT/dist/linux"
mkdir -p "$OUT_DIR"
ARCHIVE_BASE="SpaceSyntaxApp-${BUILD_NUM}-linux-${ARCH}"
STAGE_DIR="$(mktemp -d)"
cp -a "$BUNDLE_DIR" "$STAGE_DIR/$ARCHIVE_BASE"
TARBALL="$OUT_DIR/${ARCHIVE_BASE}.tar.gz"
tar -C "$STAGE_DIR" -czf "$TARBALL" "$ARCHIVE_BASE"
rm -rf "$STAGE_DIR"

SHA_CMD="sha256sum"
command -v sha256sum >/dev/null 2>&1 || SHA_CMD="shasum -a 256"
$SHA_CMD "$TARBALL" | tee "${TARBALL}.sha256"
cp -f "$BUNDLE_DIR/update.sh" "$OUT_DIR/install-linux.sh"
chmod +x "$OUT_DIR/install-linux.sh"

if [ "$INSTALL_LOCAL" = "1" ]; then
  echo ""
  echo "== Installing into ~/.local =="
  "$BUNDLE_DIR/install.sh"
fi

echo ""
echo "== Linux release build $BUILD_NAME ($BUILD_NUM) ready =="
echo "   Bundle  : $BUNDLE_DIR/SpaceSyntaxApp"
echo "   Archive : $TARBALL"
echo "   Install : $BUNDLE_DIR/install.sh"

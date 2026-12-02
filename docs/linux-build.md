# SpaceSyntaxApp — Native Linux Build Guide (Omarchy / Arch & Ubuntu / Debian)

This repository includes full native Linux desktop support (`x86_64` and `aarch64`):
- **Rust Space Syntax Engine (`core/`)**: Compiles to `libss_ffi.so` + standalone `ss-cli` (`depthmapX`-aligned Kolovou et al., 2017 angular segment analysis, `9/9` exported C-ABI entry points).
- **Flutter GTK3 Desktop Runner (`app/linux/`)**:
  - Automatically adapts window chrome to your desktop environment: native `GtkHeaderBar` on **Ubuntu GNOME**, and clean compositor-managed borderless tiling on **Omarchy (Hyprland)**, Sway, i3, and KDE Plasma.
  - Implements native `/proc/meminfo`, `sysconf`, and `statvfs` device budget reporting (`dev.leandrop0x.foreground/device`) and dynamic window titles (`dev.leandrop0x.foreground/window`).
  - Stores all studies, offline map regions, satellite tile caches, and exports cleanly under `~/.local/share/dev.leandrop0x.foreground/Documents`.

## 1. Install Build Prerequisites

### Omarchy / Arch Linux
```bash
sudo pacman -S --needed base-devel clang cmake ninja pkgconf gtk3 xz unzip curl git rustup
rustup default stable
```
If Flutter is not installed yet on Omarchy/Arch:
```bash
git clone https://github.com/flutter/flutter.git -b stable "$HOME/dev/flutter"
export PATH="$HOME/dev/flutter/bin:$HOME/.cargo/bin:$PATH"
flutter config --enable-linux-desktop
```

### Ubuntu / Debian (22.04 / 24.04+)
```bash
sudo apt-get update
sudo apt-get install -y build-essential clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev unzip curl git
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
source "$HOME/.cargo/env"
```
If Flutter is not installed yet on Ubuntu:
```bash
git clone https://github.com/flutter/flutter.git -b stable "$HOME/dev/flutter"
export PATH="$HOME/dev/flutter/bin:$HOME/.cargo/bin:$PATH"
flutter config --enable-linux-desktop
```

## 2. Build, Verify & Install

From the root of `space-syntax-app-v2`:

```bash
./tools/build-linux.sh --install
```

What `./tools/build-linux.sh --install` does:
1. Runs all `107` Rust engine & FFI unit/parity tests (`cargo test --release`).
2. Builds `libss_ffi.so` and `ss-cli` in release mode.
3. Verifies all `9/9` `ss_*` C-ABI symbols in the ELF dynamic symbol table (`nm -gD`).
4. Runs `flutter analyze --no-fatal-infos` and `flutter test --concurrency=2`.
5. Builds the release bundle (`SpaceSyntaxApp` + `lib/libss_ffi.so` + `ss-cli`), packages the portable archive `dist/linux/SpaceSyntaxApp-<build>-linux-<arch>.tar.gz` + `.sha256`, and installs:
   - App bundle: `~/.local/opt/SpaceSyntaxApp/`
   - Launcher entry: `~/.local/share/applications/dev.leandrop0x.foreground.desktop` (appears immediately in **Omarchy Walker** and **Ubuntu GNOME App Grid**)
   - CLI symlinks: `~/.local/bin/spacesyntaxapp` and `~/.local/bin/ss-cli`

#!/bin/zsh
# Always at background priority (owner, 2 Oct): on Apple silicon this keeps the run on the efficiency
# cores, so it never competes with PlaceWright. Children inherit it.
[ -z "$SS_BG" ] && exec env SS_BG=1 taskpolicy -b zsh "$0" "$@"
# Auditor's gate, run inside a given tree (default: the walkable worktree).
T=${1:-$HOME/dev/ssa-walkable}
cd "$T/core" || exit 1
echo "### tree $T @ $(git rev-parse --short HEAD) ($(git branch --show-current))"
echo "### build engine lib + cli from this tree  $(date +%H:%M:%S)"
~/.cargo/bin/cargo build --release -p ss-ffi -p ss-cli 2>&1 | tail -1
echo "### cargo test native  $(date +%H:%M:%S)"
~/.cargo/bin/cargo test --release -p ss-core -p ss-ffi 2>&1 | grep -E "^test result|FAILED|failed|panicked|error(\[|:)"
echo "### cargo test x86_64 (Rosetta)  $(date +%H:%M:%S)"
~/.cargo/bin/cargo test --release --target x86_64-apple-darwin -p ss-core -p ss-ffi 2>&1 | grep -E "^test result|FAILED|failed|panicked|error(\[|:)"
echo "### engine lib for the app tests: $(ls -la target/release/libss_ffi.dylib 2>&1 | awk '{print $5, $6, $7, $8}')"
cd ../app || exit 1
echo "### flutter analyze  $(date +%H:%M:%S)"
~/dev/flutter/bin/flutter analyze 2>&1 | tail -1
for i in 1 2 3; do
  echo "### flutter test run $i  $(date +%H:%M:%S)"
  ~/dev/flutter/bin/flutter test --ignore-timeouts 2>&1 | tail -1   # background priority runs ~40x slower; time limits would fail healthy tests
done
echo "### done $(date +%H:%M:%S)"

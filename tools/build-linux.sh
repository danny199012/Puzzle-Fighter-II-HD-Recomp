#!/usr/bin/env bash
# One-shot Linux build: fetches and builds the ReXGlue SDK at the revision this
# project was generated with, extracts the game package if needed, then
# configures and builds the game. Safe to re-run; finished steps are skipped.
#
#   tools/build-linux.sh [--jobs N]
#
# Expected layout (all siblings of this repository):
#   2B9E5C72730ECC3C082910C1530336A288DAA4F458             game package from the console
#   2B9E5C72730ECC3C082910C1530336A288DAA4F458_extracted/  created from it if missing
#   rexglue-sdk/                                            SDK checkout (cloned if missing)
#   rexglue/linux-<arch>/                                   SDK install (built if missing)
#
# Environment overrides:
#   CC / CXX       compilers (default: clang-20 / clang++-20 if present, else clang / clang++)
#   PF_PACKAGE     path to the game package file
#
# The extracted folder's location is fixed: the manifest reads it from there.

set -euo pipefail

jobs="$(nproc)"
while [[ $# -gt 0 ]]; do
    case "$1" in
        -j|--jobs) jobs="$2"; shift 2 ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

sdk_rev='bd833a2'   # ReXGlue v0.10.0.24-dev.gbd833a2, which generated this project
sdk_url='https://github.com/rexglue/rexglue-sdk'
pkg_name='2B9E5C72730ECC3C082910C1530336A288DAA4F458'

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
parent_dir="$(dirname "$project_dir")"
case "$(uname -m)" in
    aarch64|arm64) arch=arm64 ;;
    x86_64|amd64)  arch=amd64 ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
sdk_src="$parent_dir/rexglue-sdk"
sdk_install="$parent_dir/rexglue/linux-$arch"
build_dir="$project_dir/out/build/linux-$arch-release"
package="$(realpath -m -- "${PF_PACKAGE:-$parent_dir/$pkg_name}")"
game_root="$parent_dir/${pkg_name}_extracted"

if [[ -z "${CC:-}" ]]; then
    if command -v clang-20 >/dev/null; then CC=clang-20; CXX=clang++-20; else CC=clang; CXX=clang++; fi
fi
CXX="${CXX:-clang++}"

step() { printf '\n==> %s\n' "$*"; }

for tool in git cmake ninja "$CC" "$CXX"; do
    command -v "$tool" >/dev/null || {
        echo "Missing tool: $tool (see the dependency list in the README)" >&2
        exit 1
    }
done
echo "Compiler: $("$CXX" --version | head -n1)"

# --- 1. SDK source ---------------------------------------------------------
if [[ ! -d "$sdk_src/.git" ]]; then
    step "Cloning the ReXGlue SDK into $sdk_src"
    git clone "$sdk_url" "$sdk_src"
fi
if [[ "$(git -C "$sdk_src" rev-parse --short=7 HEAD)" != "$sdk_rev" ]]; then
    step "Checking out SDK revision $sdk_rev"
    git -C "$sdk_src" checkout "$sdk_rev"
fi
step "Fetching SDK submodules"
git -C "$sdk_src" submodule update --init --recursive --depth 1

# --- 2. SDK build + install ------------------------------------------------
if ! compgen -G "$sdk_install/lib*/cmake/rexglue/rexglueConfig.cmake" >/dev/null; then
    step "Building and installing the SDK into $sdk_install (this takes a while)"
    (cd "$sdk_src" && cmake --preset "linux-$arch" \
        -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
        -DCMAKE_CONFIGURATION_TYPES=Release -DCMAKE_DEFAULT_BUILD_TYPE=Release \
        -DCMAKE_CROSS_CONFIGS=Release -DCMAKE_DEFAULT_CONFIGS=Release \
        -DCMAKE_INSTALL_PREFIX="$sdk_install")
    cmake --build "$sdk_src/out/build/linux-$arch" --config Release --target install \
        --parallel "$jobs"
else
    echo "SDK already installed at $sdk_install"
fi

# --- 3. Configure the game -------------------------------------------------
step "Configuring the game"
(cd "$project_dir" && cmake --preset "linux-$arch-release" \
    -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" \
    -DCMAKE_PREFIX_PATH="$sdk_install")

# --- 4. Game data ------------------------------------------------------------
if [[ ! -f "$game_root/default.xex" ]]; then
    if [[ ! -f "$package" ]]; then
        cat >&2 <<EOF

No game data found. Copy the package from your console:
  Hdd1:\\Content\\0000000000000000\\5841086E\\000D0000\\$pkg_name
to
  $package
(or put the extracted files in $game_root) and run this script again.
EOF
        exit 1
    fi
    step "Extracting $package"
    cmake --build "$build_dir" --target extract_package --parallel "$jobs"
    "$build_dir/extract_package" "$package" "$game_root"
    [[ -f "$game_root/default.xex" ]] || {
        echo "Extraction finished but $game_root/default.xex is missing." >&2
        exit 1
    }
else
    echo "Game data present at $game_root"
fi

# --- 5. Build the game ---------------------------------------------------------
step "Building the game (codegen + compile)"
cmake --build "$build_dir" --parallel "$jobs"

step "Done: $build_dir/puzzlefighter"
echo "Launch it with: tools/run.sh"

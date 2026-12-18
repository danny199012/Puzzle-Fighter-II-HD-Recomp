#!/usr/bin/env bash
# Launch the recompiled Puzzle Fighter HD on Linux with the bring-up settings
# that are known to work: the Xenos GPU plugin, the extracted game data root,
# and a matched guest video mode / window size. Linux counterpart of run.ps1.
#
#   tools/run.sh                         # launch interactively
#   tools/run.sh --resolution 720p       # guest mode + window preset
#   tools/run.sh --seconds 30 --shot     # timed run, then screenshot
#   tools/run.sh --fullscreen
#   tools/run.sh -- --vulkan_device=0    # pass extra flags to the game
#
# Environment overrides:
#   PF_BUILD_DIR   build directory (default: out/build/linux-<arch>-release,
#                  arm64 on aarch64 hosts, amd64 otherwise)
#   PF_GAME_ROOT   extracted game data (default: ../2B9E5C72...0336A288DAA4F458_extracted)

set -euo pipefail

resolution='1280x720'
seconds=0          # 0 = run until the window is closed
fullscreen=0
shot=0             # capture out/shot.png before exiting (needs xdotool + ImageMagick, X11/XWayland)
trace=0            # verbose logging
extra_args=()      # passed through to the game after --

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -r|--resolution) resolution="$2"; shift 2 ;;
        -s|--seconds)    seconds="$2"; shift 2 ;;
        -f|--fullscreen) fullscreen=1; shift ;;
        --shot)          shot=1; shift ;;
        --trace)         trace=1; shift ;;
        -h|--help)       usage 0 ;;
        --)              shift; extra_args=("$@"); break ;;
        *) echo "Unknown option: $1" >&2; usage 1 ;;
    esac
done

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
game_dir="$(dirname "$project_dir")"
case "$(uname -m)" in
    aarch64|arm64) host_arch=arm64 ;;
    *)             host_arch=amd64 ;;
esac
build_dir="${PF_BUILD_DIR:-$project_dir/out/build/linux-$host_arch-release}"
game_root="${PF_GAME_ROOT:-$game_dir/2B9E5C72730ECC3C082910C1530336A288DAA4F458_extracted}"
# The game is launched from inside the build directory, so make both paths
# absolute first; relative ones given in the environment would break.
build_dir="$(realpath -m -- "$build_dir")"
game_root="$(realpath -m -- "$game_root")"
exe="$build_dir/puzzlefighter"

[[ -x "$exe" ]] || { echo "Build first - missing $exe" >&2; exit 1; }
[[ -d "$game_root" ]] || { echo "Missing game data root: $game_root" >&2; exit 1; }
[[ -f "$game_root/default.xex" ]] || { echo "Missing $game_root/default.xex" >&2; exit 1; }

app_args=(
    --log_level "$([[ $trace -eq 1 ]] && echo trace || echo info)"
    --gpu_plugin xenos
    --resolution "$resolution"
    --game_data_root "$game_root"
)
# The SDK always boots game:\default.xex from the data root; fullscreen
# defaults to on, so windowed mode has to be requested explicitly.
if [[ $fullscreen -eq 1 ]]; then app_args+=(--fullscreen); else app_args+=(--no-fullscreen); fi
app_args+=("${extra_args[@]}")

echo "==> Launching puzzlefighter ($resolution)"
cd "$build_dir"

if [[ $seconds -le 0 ]]; then
    exec "$exe" "${app_args[@]}"
fi

"$exe" "${app_args[@]}" &
pid=$!
sleep "$seconds"

if kill -0 "$pid" 2>/dev/null; then
    if [[ $shot -eq 1 ]]; then
        shot_path="$project_dir/out/shot.png"
        mkdir -p "$(dirname "$shot_path")"
        if command -v xdotool >/dev/null && command -v import >/dev/null; then
            win="$(xdotool search --onlyvisible --pid "$pid" 2>/dev/null | head -n1 || true)"
            if [[ -n "$win" ]]; then
                import -window "$win" "$shot_path" && echo "==> Saved $shot_path"
            else
                echo '==> Window not found; no screenshot.'
            fi
        else
            echo '==> --shot needs xdotool and ImageMagick (import); no screenshot.'
        fi
    fi
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
else
    wait "$pid"
fi

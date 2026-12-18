#!/usr/bin/env bash
# Static-recomp bring-up loop. Linux counterpart of bringup.ps1.
#
# The guest can still have entry points that codegen's static scan never
# discovers, so a launch may surface one as a FATAL "Call to invalid or
# unregistered function". This script repeatedly: runs the game, reads the
# trapping address, adds a [functions] override for it, regenerates, rebuilds
# and relaunches.
#
# The override end address is the next registered function above the trap,
# which is where the unknown function must end (codegen already split the
# segment there).
#
#   tools/bringup.sh [--max-iterations N] [--run-seconds S]
#
# Environment overrides:
#   PF_BUILD_DIR   build directory (default: out/build/linux-<arch>-release,
#                  arm64 on aarch64 hosts, amd64 otherwise)
#   PF_GAME_ROOT   extracted game data (default: ../2B9E5C72...0336A288DAA4F458_extracted)
#   REXGLUE        path to the rexglue CLI (default: found on PATH)

set -euo pipefail

max_iterations=40
run_seconds=18

while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-iterations) max_iterations="$2"; shift 2 ;;
        --run-seconds)    run_seconds="$2"; shift 2 ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
game_dir="$(dirname "$project_dir")"
case "$(uname -m)" in
    aarch64|arm64) host_arch=arm64 ;;
    *)             host_arch=amd64 ;;
esac
build_dir="${PF_BUILD_DIR:-$project_dir/out/build/linux-$host_arch-release}"
out_dir="$project_dir/out"
manifest="$project_dir/puzzlefighter_manifest.toml"
overrides="$project_dir/puzzlefighter_overrides.toml"
register="$project_dir/generated/default/puzzlefighter_register.cpp"
game_root="${PF_GAME_ROOT:-$game_dir/2B9E5C72730ECC3C082910C1530336A288DAA4F458_extracted}"
# The game is launched from inside the build directory, so make both paths
# absolute first; relative ones given in the environment would break.
build_dir="$(realpath -m -- "$build_dir")"
game_root="$(realpath -m -- "$game_root")"
exe="$build_dir/puzzlefighter"
rexglue="${REXGLUE:-$(command -v rexglue || true)}"
[[ -n "$rexglue" ]] && rexglue="$(realpath -m -- "$rexglue")"

step() { echo "==> $*"; }

for required in "$rexglue" "$exe" "$manifest" "$overrides" "$game_root"; do
    [[ -n "$required" && -e "$required" ]] || {
        echo "Missing required path: ${required:-rexglue (set REXGLUE or add it to PATH)}" >&2
        exit 1
    }
done
mkdir -p "$out_dir"

# Addresses codegen currently emits into the dispatch table, ascending (decimal).
registered_addresses() {
    grep -oE 'SetFunction\(0x[0-9A-Fa-f]{8}' "$register" |
        sed 's/SetFunction(//' | while read -r a; do printf '%d\n' "$a"; done | sort -n -u
}

add_override() { # $1 address, $2 end (decimal)
    printf '\n# Auto-discovered entry point (unregistered guest function).\n[functions."0x%08X"]\nparent = 0\nend = 0x%08X\n' \
        "$1" "$2" >> "$overrides"
}

invoke_codegen() {
    (cd "$project_dir" && "$rexglue" codegen "$manifest" --ignore-stamp \
        > "$out_dir/cg.out.log" 2> "$out_dir/cg.err.log") ||
        { echo "codegen failed; see $out_dir/cg.err.log" >&2; exit 1; }
}

invoke_build() {
    # A relink of the recomp library is slow; allow well past a normal timeout.
    timeout 600 cmake --build "$build_dir" > "$out_dir/b.out.log" 2> "$out_dir/b.err.log" ||
        { echo "build failed; see $out_dir/b.out.log" >&2; exit 1; }
}

# Runs the game for $1 seconds. Sets: survived (0/1), trap_addr (hex string or empty).
invoke_game() {
    local game_log="$out_dir/game.out.log"
    (cd "$build_dir" && exec "$exe" --log_level info --gpu_plugin xenos \
        --game_data_root "$game_root" --no-fullscreen \
        --window_width 1280 --window_height 720) > "$game_log" 2> "$out_dir/game.err.log" &
    local pid=$!
    sleep "$1"
    survived=0
    if kill -0 "$pid" 2>/dev/null; then
        survived=1
        kill "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true

    trap_addr=$(cat "$game_log" "$out_dir/game.err.log" "$build_dir"/logs/*.log 2>/dev/null |
        grep -oE 'unregistered function at guest address 0x[0-9A-Fa-f]+' |
        tail -n1 | grep -oE '[0-9A-Fa-f]+$' || true)
}

step "Starting bring-up loop (max $max_iterations iterations)"
fixed=0

for ((i = 1; i <= max_iterations; i++)); do
    step "Iteration $i: launching"
    rm -f "$build_dir"/logs/*.log
    invoke_game "$run_seconds"

    if [[ -z "$trap_addr" ]]; then
        if [[ $survived -eq 1 ]]; then
            step "No trap and the game is still running after ${run_seconds}s - stopping."
            step "Bring-up complete. Applied $fixed override(s) this session."
            exit 0
        fi
        step "Exited without a dispatch trap. Stopping for manual inspection."
        tail -n 40 "$out_dir/game.err.log"
        exit 1
    fi

    addr=$((16#$trap_addr))
    step "Trapped at 0x$trap_addr"

    next=$(registered_addresses | awk -v a="$addr" '$1 > a { print; exit }')
    if [[ -z "$next" ]]; then
        step "No registered function above the trap; cannot infer an end."
        exit 1
    fi
    if (( next - addr > 0x400 )); then
        step "$(printf 'Implausible span to next function (0x%X); stopping.' $((next - addr)))"
        exit 1
    fi

    add_override "$addr" "$next"
    step "$(printf 'Added override: 0x%08X .. 0x%08X' "$addr" "$next")"

    invoke_codegen
    invoke_build
    fixed=$((fixed + 1))
done

step "Reached the iteration cap with $fixed override(s) applied."
exit 0

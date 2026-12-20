#!/usr/bin/env bash
# The probe now depends on native PiP and other host modules. Compile the actual
# complete app + extension instead of an incomplete extracted source subset.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:?Specify a fresh experimental build diagnostics directory}
exec bash Scripts/build-ios.sh "$out" experimental-check

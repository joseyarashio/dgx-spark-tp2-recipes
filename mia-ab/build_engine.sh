#!/bin/bash
# Phase A: build the Mia v1.4.5 engine (ashhart/TensorFold @83b5b7f1 + 109 patches) on the CPU, inside a
# memory-capped throwaway container so the serving ranks keep their RAM. Mirrors zig/Dockerfile's build steps.
# Usage: build_engine.sh [serve|assets|grammar|all]   (default: serve)
set -euo pipefail
W=/home/joseyarashio/mia-ab
STEP=${1:-serve}
IMG=${BUILD_IMG:-tensorfold-glm53:v0.6.0}   # FROM nvcr.io/nvidia/pytorch:26.07-py3 (Mia's BASE_IMAGE), CUDA 13.3
MEM=${BUILD_MEM:-1536m}                     # RAM cap; overflow goes to swap, not to the serving ranks
JOBS=${BUILD_JOBS:-2}
mkdir -p "$W/build/out" "$W/build/cache" "$W/build/logs"
LOG="$W/build/logs/$STEP-$(date +%Y%m%d_%H%M%S).log"
echo "MemAvailable before: $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB" | tee "$LOG"
case "$STEP" in
  serve) CMD='cd /src && mkdir -p /out/share /out/lib &&
    nvcc -fatbin -O3 -std=c++17 -gencode=arch=compute_121,code=sm_121 -o /out/share/tp_mailbox.fatbin zig/src/fabric/tp/mailbox.cu &&
    zig build dsv41-serve -Dnvcc=/usr/local/cuda/bin/nvcc -Ddsv41-nvcc=/usr/local/cuda/bin/nvcc \
      -Dtp-fatbin=/out/share/tp_mailbox.fatbin -Dsm=121 -Doptimize=ReleaseFast --prefix /out -j'"$JOBS"' &&
    ls -la /out/bin' ;;
  assets) CMD='cd /src && zig build dsv41-assets dsv41-engram-pack -Doptimize=ReleaseFast --prefix /out -j'"$JOBS"' && ls -la /out/bin' ;;
  grammar) CMD='test -d /deps/xgrammar || git clone -q --depth 1 --branch v0.2.8 --recurse-submodules --shallow-submodules https://github.com/mlc-ai/xgrammar /deps/xgrammar;
    test "$(git -C /deps/xgrammar rev-parse HEAD)" = 97787376faee5ed8466cfad57c99855e4ce2f6aa &&
    cd /src && zig build grammar -Dxgrammar=/deps/xgrammar -Doptimize=ReleaseFast --prefix /grammar -j'"$JOBS"' &&
    mkdir -p /out/lib && cp /grammar/native/lib/libtfgrammar.so /out/lib/ && ls -la /out/lib' ;;
  *) echo "unknown step $STEP"; exit 2 ;;
esac
nice -n 19 docker run --rm --name "${BUILD_NAME:-mia-build-$STEP}" --network host --user "$(id -u):$(id -g)" \
  --memory="$MEM" --memory-swap=16g --cpus="${BUILD_CPUS:-4}" --cpuset-cpus="${BUILD_CPUSET:-0-4,10-14}" \
  -e HOME=/tmp -e ZIG_GLOBAL_CACHE_DIR=/cache/zig-global -e ZIG_LOCAL_CACHE_DIR=/cache/zig-local \
  -e PATH=/zig:/usr/local/cuda/bin:/usr/bin:/bin \
  -v "$W/tf-patched:/src" -v "$W/build/out:/out" -v "$W/build/cache:/cache" -v "$W/build/deps:/deps" \
  -v /home/joseyarashio/.local/share/zig-0.17.0:/zig:ro \
  --entrypoint bash "$IMG" -c "$CMD" 2>&1 | tee -a "$LOG"
rc=${PIPESTATUS[0]}
echo "rc=$rc MemAvailable after: $(awk '/MemAvailable/{printf "%.2f", $2/1048576}' /proc/meminfo) GiB" | tee -a "$LOG"
exit "$rc"

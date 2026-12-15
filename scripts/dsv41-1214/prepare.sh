#!/bin/bash
# 1214 (nixlab EXL3 2.9bpw) preparation, all CPU/disk, live 1017 untouched:
# wait download -> verify sha256 -> rank cache r0/r1 (CPU) -> 1214 vision bias + kit -> template parity -> sync Node 2.
set -uo pipefail
H=/home/joseyarashio
W=joseyarashio@10.100.184.1
D=$H/.cache/dsv41-1214
M=$H/models/DeepSeek-V4.1-Flash-1214-EXL3-2.9bpw-nixlab
RC=$H/.cache/dsv41-1214-rank-cache/tf-ds-rank
KIT=$H/dsv41-1214-kit
BIN=$H/TensorFold-dsv41-zig/out/bin/tf-dsv41-rank-cache
LOG=$D/prepare.log
SSH="ssh -o BatchMode=yes"
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
die() { log "FAIL: $*"; touch "$D/PREP_FAILED"; exit 1; }
rm -f "$D/PREP_DONE" "$D/PREP_FAILED"

log "=== prepare start ==="
while [ ! -f "$D/NIXLAB_DL_DONE" ]; do
  systemctl --user is-active -q dsv41-1214-nixlab-dl || { [ -f "$D/NIXLAB_DL_DONE" ] || die "download unit ended without NIXLAB_DL_DONE"; }
  sleep 30
done
log "download done: $(du -sh $M | cut -f1)"

# 1. sizes + LFS sha256 against the HF tree at revision 307f7d7c
python3 - "$M" "$D/nixlab_expected.json" > "$D/sha_jobs.txt" <<'PY' || die "size check"
import json, os, sys
m, exp = sys.argv[1], json.load(open(sys.argv[2]))
bad = [p for p, v in exp.items() if not os.path.isfile(os.path.join(m, p)) or os.path.getsize(os.path.join(m, p)) != v["size"]]
if bad: sys.exit(f"size/missing: {bad[:5]}")
for p, v in exp.items():
    if v["sha256"]: print(f'{v["sha256"]}  {p}')
PY
log "sizes ok ($(wc -l < $D/sha_jobs.txt) LFS files); sha256..."
( cd "$M" && split -n l/4 "$D/sha_jobs.txt" "$D/sha_part." && for f in "$D"/sha_part.*; do sha256sum -c --quiet "$f" & done; wait ) > "$D/sha_check.log" 2>&1
grep -q -E "FAILED|錯誤|WARNING" "$D/sha_check.log" && die "sha256 mismatch: $(head -3 $D/sha_check.log)"
rm -f "$D"/sha_part.*
log "sha256 ok"

# 2. template parity: keep the served (1017) template, verified 32/32 identical to 1214 encoding.py
cp -n "$M/chat_template.jinja" "$M/chat_template.jinja.nixlab"
cp "$H/models/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw/chat_template.jinja" "$M/chat_template.jinja"
python3 - "$M" <<'PY' || die "tokenizer_config"
import json, os, sys
m = sys.argv[1]; p = os.path.join(m, "tokenizer_config.json")
c = json.load(open(p)); c["chat_template"] = open(os.path.join(m, "chat_template.jinja")).read()
json.dump(c, open(p, "w"), ensure_ascii=False, indent=2)
PY
cmp -s "$H/models/DeepSeek-V4.1-Flash-1017-EXL3-2.9bpw/tokenizer.json" "$M/tokenizer.json" && log "tokenizer.json identical to 1017" || log "WARN tokenizer.json differs from 1017"

# 3. rank caches on CPU (one at a time)
mkdir -p "$RC"
for r in 0 1; do
  if ls "$RC"/rank${r}of2-*.bin >/dev/null 2>&1; then log "rank$r cache exists"; continue; fi
  t0=$(date +%s)
  "$BIN" "$M" "$RC" $r 2 > "$D/rank_cache_r$r.log" 2>&1 || die "rank$r cache: $(tail -3 $D/rank_cache_r$r.log)"
  log "rank$r cache ok in $(( $(date +%s) - t0 ))s: $(ls -la $RC/rank${r}of2-*.bin | awk '{print $5, $9}')"
done

# 4. 1214 vision bias (43 F32 bias_vl, byte copy from the checkpoint) + kit (shared kernels/rope/token map by symlink)
mkdir -p "$KIT/vision"
for e in aot cubins dsv41_token_map.json engram.json rope-compressed-cos.f32 rope-compressed-sin.f32 rope.json rope-plain-cos.f32 rope-plain-sin.f32; do
  ln -sfn "$H/dsv41-2m-kit/$e" "$KIT/$e"
done
ln -sfn "$H/dsv41-tensorfold-tp2/kit/vision/torch_fmha_sm120.cubin" "$KIT/vision/torch_fmha_sm120.cubin"
python3 "$H/TensorFold-p19/tools/dsv41-zig/kit/make_bias_vl.py" "$M" "$KIT/vision/gate_bias_vl.safetensors" >> "$LOG" 2>&1 || die "make_bias_vl"
cmp -s "$KIT/vision/gate_bias_vl.safetensors" "$H/dsv41-1017-kit/vision/gate_bias_vl.safetensors" && log "WARN: 1214 bias_vl file identical to 1017's" || log "bias_vl differs from 1017 kit (expected)"
python3 - "$KIT/vision/gate_bias_vl.safetensors" >> "$LOG" 2>&1 <<'PY'
# compare against the official 1214 checkpoint bytes (HTTP range), non-fatal
import json, struct, sys, time, urllib.request
def U(u, h=None):
    for i in range(6):
        try: return urllib.request.urlopen(urllib.request.Request(u, headers=h or {}), timeout=60).read()
        except Exception:
            if i == 5: raise
            time.sleep(3 + 2 * i)
f = open(sys.argv[1], "rb"); n = struct.unpack("<Q", f.read(8))[0]; hd = json.loads(f.read(n)); base = 8 + n; blob = f.read()
R = "https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214/resolve/1589ebaad349c28fa53ee02584ff0b48c1728522/"
idx = json.loads(U(R + "model.safetensors.index.json"))["weight_map"]
same = 0; bad = []; cache = {}
for k, v in hd.items():
    if k == "__metadata__": continue
    s = idx[k]
    if s not in cache:
        m = struct.unpack("<Q", U(R + s, {"Range": "bytes=0-7"}))[0]
        cache[s] = (8 + m, json.loads(U(R + s, {"Range": f"bytes=8-{7 + m}"})))
    b0, h = cache[s]; a, b = h[k]["data_offsets"]
    off = U(R + s, {"Range": f"bytes={b0 + a}-{b0 + b - 1}"})
    mine = blob[v["data_offsets"][0]:v["data_offsets"][1]]
    (same := same + 1) if (h[k]["dtype"] == v["dtype"] and off == mine) else bad.append(k)
print(f"bias_vl vs official 1214: {same} identical, mismatched {bad[:5]}")
PY

# 5. Node 2: rank1 cache, model small files (rank1 reads config.json), kit, rank1.sh is written by the switch step
$SSH $W "mkdir -p $RC $M $KIT/vision" || die "node2 mkdir"
rsync -a --partial --inplace -e "ssh -o BatchMode=yes -c aes128-gcm@openssh.com -o Compression=no" "$RC"/rank1of2-*.bin "$W:$RC/" || die "rsync rank1 cache"
rsync -a --exclude '*.safetensors' "$M/" "$W:$M/" || die "rsync model small files"
rsync -a "$KIT/" "$W:$KIT/" || die "rsync kit"
l=$(sha256sum "$RC"/rank1of2-*.bin | cut -c1-64); r=$($SSH $W "sha256sum $RC/rank1of2-*.bin | cut -c1-64")
[ "$l" = "$r" ] || die "rank1 cache sha differs on node2"
$SSH $W "ls -L $KIT/aot/aot.json $KIT/vision/torch_fmha_sm120.cubin $KIT/dsv41_token_map.json $H/dsv41-engram-1214/model-00048-of-00048.safetensors" >> "$LOG" 2>&1 || die "node2 kit/engram links"
log "node2 synced (rank1 cache sha ${l:0:16})"
touch "$D/PREP_DONE"
log "=== prepare done ==="

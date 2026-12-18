# p21pred: OpenAI `prediction` copy drafts (rank0 only)

Engine: TensorFold-p20 branch p21-prediction @ ac874a7fc1 (= p20 0d2b0be1b4 + 1 commit)
Binary: /home/joseyarashio/TensorFold-dsv41-zig/out.p21pred/native/bin/tensorfold-native
sha256 701ea0aacbf16e20ac55f77ac4e9f0d6ccb5945301f99905714f4ca34e1d9d62 (md5 701e6eff)
Build:  zig build native -Doptimize=fast -Dfatbins=/home/joseyarashio/TensorFold-dsv41-zig/fatbins -p out.p21pred
Rank1:  unchanged (no dsv41 family / wire changes); keep out/bin/tf-dsv41-lanes md5 19b96878.

## Deploy (owner's window only; restarts the service)
cp ~/.cache/dsv41-1214-logs/rank0.sh ~/.cache/dsv41-1214-logs/rank0.sh.bak.p20
sed -i 's#/out.p20/native/bin/tensorfold-native#/out.p21pred/native/bin/tensorfold-native#' ~/.cache/dsv41-1214-logs/rank0.sh
grep -n tensorfold-native ~/.cache/dsv41-1214-logs/rank0.sh
# restart both ranks with the usual start script (start-dsv41.sh), then:
curl -s localhost:8888/v1/chat/completions -H 'content-type: application/json' -d '{"model":"current","messages":[{"role":"user","content":"Repeat exactly: def f(x):\n    return x + 1"}],"prediction":{"type":"content","content":"def f(x):\n    return x + 1"},"temperature":0,"max_tokens":64,"reasoning_effort":"none"}' | jq '.usage.completion_tokens_details, .speculative'
# exactness gate: same request with "draft": false must give the same tensorfold.token_sha

## Rollback
cp ~/.cache/dsv41-1214-logs/rank0.sh.bak.p20 ~/.cache/dsv41-1214-logs/rank0.sh   # back to out.p20 (sha256 1f5b5ca0...)
# restart with start-dsv41.sh. Without a binary swap: TF_DS_PREDICTION=0 in rank0.sh disables the feature.

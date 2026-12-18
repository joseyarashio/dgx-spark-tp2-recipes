#!/usr/bin/env python3
"""x3gm S2: cold needle prompts (3 needles at 10/50/90% depth) as tf-dsv41-lanes --requests JSON, via prod /tokenize."""
import json, urllib.request, uuid, sys
S=["Distributed storage engines reconcile write-ahead logs across quorum replicas while bounding tail latency under compaction.",
"High-frequency telemetry collectors partition ring buffers per NUMA domain to avoid cross-socket cache line invalidations.",
"Formal verification of asynchronous consensus protocols relies on inductive invariants over monotonically advancing epochs.",
"Adaptive congestion control estimates bottleneck bandwidth and minimum round-trip propagation delay from packet acknowledgments."]
def tok(content):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":content}],"reasoning_effort":"none"}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/tokenize",data=body,headers={"content-type":"application/json"})
    return json.load(urllib.request.urlopen(r,timeout=300))
out={"requests":[]}; meta={}
for n_rep,name in ((1600,"n50k"),(3260,"n100k")):
    salt=uuid.uuid4().hex[:8]
    nd=[(0.10,"ALPHA_CODE",f"COBALT-{salt}-4821"),(0.50,"BETA_CODE",f"QUARTZ-{salt}-9137"),(0.90,"GAMMA_CODE",f"AMBER-{salt}-2604")]
    bl=[f"[DOC-{salt}-{i:05d}] {S[i%4]} Metric checksum={((i*2654435761)^0x5A3C)&0xFFFF:04x}." for i in range(n_rep)]
    for f,k,v in reversed(nd): bl.insert(int(len(bl)*f),f"[CLASSIFIED-RECORD-{salt}] The exact verified {k} is {v}. Record this value verbatim.")
    q="\n\nList the exact values for ALPHA_CODE, BETA_CODE, GAMMA_CODE from the CLASSIFIED-RECORD lines above. Reply concisely with all values."
    t=tok("\n".join(bl)+q)
    out["requests"].append({"name":name,"prompt":t["tokens"],"max_tokens":48,"temperature":0})
    meta[name]={"tokens":t["count"],"needles":[v for _,_,v in nd]}
    print(name,t["count"],file=sys.stderr)
json.dump(out,open("needles.json","w")); json.dump(meta,open("needles_meta.json","w"),indent=1)

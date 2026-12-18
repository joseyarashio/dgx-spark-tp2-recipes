import json, sys, time, urllib.request, concurrent.futures as cf
B="http://127.0.0.1:8888/v1/chat/completions"
def one(i, seed=None, temp=0.3, tag=""):
    body={"model":"current","messages":[{"role":"user","content":f"Count from 1 to 60 in words, item {i}."}],"max_tokens":256,"temperature":temp,"seed":100+i if seed is None else seed,"reasoning_effort":"none"}
    r=json.loads(urllib.request.urlopen(urllib.request.Request(B,data=json.dumps(body).encode(),headers={"Content-Type":"application/json"}),timeout=600).read())
    c=r["choices"][0]; tf=r.get("tensorfold") or {}
    return {"tag":tag,"i":i,"finish":c["finish_reason"],"tokens":r["usage"]["completion_tokens"],"sha":tf.get("token_sha"),"content":(c["message"].get("content") or "")[:160]}
out=[]
for i in range(4): out.append(one(i,tag="seq_t0.3"))
with cf.ThreadPoolExecutor(4) as ex: out+=list(ex.map(lambda i: one(i,tag="conc4_t0.3"), range(4)))
for i in range(4): out.append(one(i,temp=0.0,tag="seq_t0"))
with cf.ThreadPoolExecutor(4) as ex: out+=list(ex.map(lambda i: one(i,temp=0.0,tag="conc4_t0"), range(4)))
for o in out: print(json.dumps(o, ensure_ascii=False))
json.dump(out, open(sys.argv[1],"w"), indent=1, ensure_ascii=False)

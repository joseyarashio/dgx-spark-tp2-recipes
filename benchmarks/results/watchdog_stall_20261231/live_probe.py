import json,time,threading,urllib.request
def metrics():
    t=urllib.request.urlopen("http://127.0.0.1:8888/metrics",timeout=5).read().decode()
    d={}
    for l in t.splitlines():
        if l.startswith("#") or "_bucket" in l: continue
        k,v=l.rsplit(" ",1); d[k]=float(v)
    h=json.load(urllib.request.urlopen("http://127.0.0.1:8888/health",timeout=5))
    return d,h["live"]
keys=["tensorfold:requests_running","tensorfold:generation_tokens_running","tensorfold:decode_rounds_total","tensorfold:generation_tokens_total","tensorfold:prompt_tokens_total","tensorfold:mtp_drafted_total","tensorfold:kv_cache_usage_ratio{pool=\"0\"}"]
def req(prompt,mt):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":prompt}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":False}}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/v1/chat/completions",body,{"Content-Type":"application/json"})
    t=time.time(); out=json.load(urllib.request.urlopen(r,timeout=600)); print("REQ done",round(time.time()-t,1),out["usage"],flush=True)
import random
random.seed(time.time())
words=" ".join(f"item{random.randint(0,10**9)}" for _ in range(9000))  # ~uncached long prompt
th=threading.Thread(target=req,args=(words+"\n\nSummarize in one line, then write a 600-word story.",700)); th.start()
t0=time.time()
while th.is_alive():
    d,l=metrics(); print(round(time.time()-t0,1),[d.get(k) for k in keys],l,flush=True); time.sleep(1.5)

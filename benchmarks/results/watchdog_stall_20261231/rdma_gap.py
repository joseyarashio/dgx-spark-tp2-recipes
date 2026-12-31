import json,time,threading,urllib.request,random
H=["/sys/class/infiniband/rocep1s0f0/ports/1/counters/port_xmit_data","/sys/class/infiniband/roceP2p1s0f0/ports/1/counters/port_xmit_data"]
def rd(): return sum(int(open(p).read()) for p in H)
def req(prompt,mt,think=False):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":prompt}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":think}}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/v1/chat/completions",body,{"Content-Type":"application/json"})
    t=time.time(); out=json.load(urllib.request.urlopen(r,timeout=900)); print("REQ done",round(time.time()-t,1),out["usage"]["prompt_tokens"],out["usage"]["completion_tokens"],flush=True)
random.seed(time.time())
big=" ".join(f"q{random.randint(0,10**9)}" for _ in range(60000))
ths=[threading.Thread(target=req,args=(big+"\nReply OK.",20)),
     threading.Thread(target=req,args=("Write a 1500-word essay on rivers.",1500)),
     threading.Thread(target=req,args=("請詳細推導 1+2+...+n 的公式。",1500,True))]
for t in ths: t.start(); time.sleep(2)
last=rd(); lt=time.time(); t0=lt; maxgap=0; samples=0
while any(t.is_alive() for t in ths):
    time.sleep(0.1); v=rd(); now=time.time(); samples+=1
    if v!=last: last=v; lt=now
    else: maxgap=max(maxgap,now-lt)
print("samples",samples,"dur",round(time.time()-t0,1),"max flat gap s",round(maxgap,2))

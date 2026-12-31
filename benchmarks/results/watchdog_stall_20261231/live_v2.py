# Live false-positive test for candidate v2 (observe mode, production defaults, DEBUG=1 logs every exit reason).
# Phase A: one prefill-only 400K cold prompt (engine counters flat throughout). Phase B: mixed prefill+decode+thinking.
import json,time,threading,urllib.request,random,subprocess,os,collections
D=os.path.dirname(os.path.abspath(__file__)); LOG=D+"/live_v2_wd.log"
def req(content,mt,think=False):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":content}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":think}}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/v1/chat/completions",body,{"Content-Type":"application/json"})
    t=time.time(); out=json.load(urllib.request.urlopen(r,timeout=900)); print(" REQ",round(time.time()-t,1),out["usage"]["prompt_tokens"],out["usage"]["completion_tokens"],flush=True)
def phase(name,ths):
    open(LOG,"a").write(f"=== {name}\n")
    for t in ths: t.start()
    time.sleep(3); runs=0
    env=dict(os.environ,LOG=LOG,STATE=D+"/live_v2_state",DEBUG="1",STALL_MODE="observe")
    while any(t.is_alive() for t in ths):
        subprocess.run(["bash","/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh"],env=env); runs+=1
    for t in ths: t.join()
    print(name,"runs",runs,flush=True)
random.seed(time.time())
mk=lambda n,p: " ".join(f"{p}{random.randint(0,10**9)}" for _ in range(n))
phase("A prefill-only 400K",[threading.Thread(target=req,args=(mk(100000,"a")+"\nReply OK.",3))])
phase("B mixed",[threading.Thread(target=req,args=(mk(60000,"b")+"\nReply OK.",3)),threading.Thread(target=req,args=("Write a 2500-word essay on deserts.",2500)),threading.Thread(target=req,args=("詳細證明根號2是無理數，並推廣到根號p。",2500,True))])
c=collections.Counter()
for l in open(LOG):
    if l.startswith("==="): ph=l.strip(); continue
    k=l.split("2c: ",1)[-1].split(" (+")[0].split(" after")[0].strip()
    c[(ph,k)]+=1
for k,v in sorted(c.items()): print(v,k)

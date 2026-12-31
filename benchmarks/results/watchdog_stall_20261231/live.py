import json,time,threading,urllib.request,random,subprocess,os
def req(content,mt,think=False):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":content}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":think}}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/v1/chat/completions",body,{"Content-Type":"application/json"})
    t=time.time(); out=json.load(urllib.request.urlopen(r,timeout=900)); print(" REQ",round(time.time()-t,1),out["usage"]["prompt_tokens"],out["usage"]["completion_tokens"],flush=True)
random.seed(time.time())
big=" ".join(f"w{random.randint(0,10**9)}" for _ in range(60000))
ths=[threading.Thread(target=req,args=(big+"\nReply OK.",5)),threading.Thread(target=req,args=("Write a 2500-word essay on mountains.",2500)),threading.Thread(target=req,args=("證明質數有無窮多個，並詳細討論三種證法。",2500,True))]
for t in ths: t.start()
time.sleep(3)
env=dict(os.environ,DRY_RUN="1",LOG=os.getcwd()+"/live_wd.log",STATE=os.getcwd()+"/live_state",STALL_S="120")
runs=0
while any(t.is_alive() for t in ths):
    t0=time.time(); p=subprocess.run(["bash","/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh"],env=env,capture_output=True,text=True); runs+=1
    print("watchdog run",runs,"rc",p.returncode,"wall",round(time.time()-t0,1),flush=True)
for t in ths: t.join()
print("LOG:",open(os.getcwd()+"/live_wd.log").read() if os.path.exists(os.getcwd()+"/live_wd.log") else "(empty)")

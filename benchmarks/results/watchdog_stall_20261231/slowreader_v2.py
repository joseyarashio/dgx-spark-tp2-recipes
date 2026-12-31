# Fable #2: does requests_running stay >0 after generation ends while a client holds the socket unread?
# Also: does an aborted client return the gauge to 0? Run candidate (observe, DEBUG) during the hold.
import socket,json,time,urllib.request,subprocess,os
D=os.path.dirname(os.path.abspath(__file__)); LOG=D+"/slowreader_wd.log"
def running():
    t=urllib.request.urlopen("http://127.0.0.1:8888/metrics",timeout=5).read().decode()
    return int([l for l in t.splitlines() if l.startswith("tensorfold:requests_running ")][0].split()[1])
def stream_req(mt):
    s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,4096); s.connect(("127.0.0.1",8888))
    body=json.dumps({"model":"current","stream":True,"messages":[{"role":"user","content":"Write a long story."}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":False}}).encode()
    s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n"%len(body)+body); return s
# 1) unread socket, 2500 tokens, hold 300 s past generation
s=stream_req(2500); t0=time.time(); ended=None; env=dict(os.environ,LOG=LOG,STATE=D+"/sr_state",DEBUG="1",STALL_MODE="observe")
while time.time()-t0<420:
    r=running()
    if r==0 and ended is None: ended=time.time()-t0; print("gauge 0 at",round(ended,1),"s (socket still unread)",flush=True)
    if r>0 and time.time()-t0>30:
        subprocess.run(["bash","/home/joseyarashio/dgx-spark-tp2-recipes/scripts/cluster_watchdog.candidate.sh"],env=env)
    else: time.sleep(5)
    if ended and time.time()-t0-ended>60: break
print("unread-hold: running gauge", "returned to 0 at %.1fs"%ended if ended else "STILL >0 after 420 s", flush=True)
s.close(); time.sleep(3); print("after close running",running())
# 2) abort mid-stream
s=stream_req(4000); time.sleep(8); print("mid-stream running",running()); s.close(); time.sleep(4); print("after abort running",running(),flush=True)
print("watchdog log:"); print(open(LOG).read() if os.path.exists(LOG) else "(empty)")

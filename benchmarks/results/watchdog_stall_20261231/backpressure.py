import socket,json,time,urllib.request
H=["/sys/class/infiniband/rocep1s0f0/ports/1/counters/port_xmit_data","/sys/class/infiniband/roceP2p1s0f0/ports/1/counters/port_xmit_data"]
def rd(): return sum(int(open(p).read()) for p in H)
def m():
    t=urllib.request.urlopen("http://127.0.0.1:8888/metrics",timeout=5).read().decode()
    return {l.split()[0]:l.split()[1] for l in t.splitlines() if l.startswith("tensorfold:requests_running") or l.startswith("tensorfold:generation_tokens_running")}
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,4096); s.connect(("127.0.0.1",8888))
body=json.dumps({"model":"current","stream":True,"messages":[{"role":"user","content":"Write an extremely long story, never stop."}],"max_tokens":20000,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":False}}).encode()
s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n"%len(body)+body)
last=rd(); lt=time.time(); t0=lt
for i in range(40):
    time.sleep(3); v=rd(); now=time.time()
    flat = round(now-lt,1) if v==last else 0
    if v!=last: last=v; lt=now
    print(round(now-t0),m(),"rdma_flat_s",flat,flush=True)
s.close(); time.sleep(3); print("after close",m())

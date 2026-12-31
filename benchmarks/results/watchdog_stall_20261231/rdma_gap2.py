import json,time,threading,urllib.request,random,base64,zlib,struct
H=["/sys/class/infiniband/rocep1s0f0/ports/1/counters/port_xmit_data","/sys/class/infiniband/roceP2p1s0f0/ports/1/counters/port_xmit_data"]
def rd(): return sum(int(open(p).read()) for p in H)
def running():
    t=urllib.request.urlopen("http://127.0.0.1:8888/metrics",timeout=5).read().decode()
    return int([l for l in t.splitlines() if l.startswith("tensorfold:requests_running ")][0].split()[1])
def png(w=640,h=480):
    raw=b"".join(b"\x00"+bytes([(x*7+y*3)%256 for x in range(w) for _ in range(3)]) for y in range(h))
    c=lambda t,d: struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d)&0xffffffff)
    return b"\x89PNG\r\n\x1a\n"+c(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))+c(b"IDAT",zlib.compress(raw))+c(b"IEND",b"")
def req(content,mt):
    body=json.dumps({"model":"current","messages":[{"role":"user","content":content}],"max_tokens":mt,"temperature":0.3,"chat_template_kwargs":{"enable_thinking":False}}).encode()
    r=urllib.request.Request("http://127.0.0.1:8888/v1/chat/completions",body,{"Content-Type":"application/json"})
    t=time.time(); out=json.load(urllib.request.urlopen(r,timeout=900)); print(" REQ",round(time.time()-t,1),out["usage"]["prompt_tokens"],flush=True)
def watch(name,fn):
    th=threading.Thread(target=fn); th.start()
    last=rd(); lt=time.time(); maxgap=0; gaprun=0
    while th.is_alive():
        time.sleep(0.2); v=rd(); now=time.time()
        if v!=last: last=v; lt=now
        else:
            try: r=running()
            except Exception: r=-1
            if r>0: maxgap=max(maxgap,now-lt)
    print(name,"max flat RDMA gap while running>0:",round(maxgap,2),"s",flush=True)
random.seed(time.time())
big=" ".join(f"z{random.randint(0,10**9)}" for _ in range(100000))
watch("A pure 400K prefill",lambda: req(big+"\nReply OK.",5))
img="data:image/png;base64,"+base64.b64encode(png()).decode()
watch("B vision",lambda: req([{"type":"text","text":"Describe the image in 100 words."},{"type":"image_url","image_url":{"url":img}}],200))

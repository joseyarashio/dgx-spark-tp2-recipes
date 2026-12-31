# fake rank0 for cluster_watchdog tests; behaviour is driven by files in this directory
import http.server,socketserver,os,time
D=os.path.dirname(os.path.abspath(__file__))
f=lambda n: os.path.exists(os.path.join(D,n))
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_GET(self):
        if self.path=="/health":
            code=503 if f("health_503") else 200; self.send_response(code); self.end_headers(); self.wfile.write(b'{"status":"ok"}'); return
        if self.path=="/metrics":
            if f("metrics_hang"): time.sleep(30)
            if f("metrics_delay"): time.sleep(float(open(os.path.join(D,"metrics_delay")).read() or 4.9))
            code=500 if f("metrics_500") else 200
            b=open(os.path.join(D,"metrics.txt"),"rb").read()
            self.send_response(code); self.end_headers(); self.wfile.write(b); return
        self.send_response(404); self.end_headers()
    def do_POST(self):
        n=int(self.headers.get("Content-Length",0)); self.rfile.read(n)
        open(os.path.join(D,"probe_count"),"a").write("x")
        if f("probe_hang"): time.sleep(60)
        self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
class S(socketserver.ThreadingMixIn,http.server.HTTPServer): daemon_threads=True
S(("127.0.0.1",18899),H).serve_forever()

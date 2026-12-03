# tests/smoke-kit.sh 전용 System One mock 서버. 사용: python3 -I tests/decider-mock.py <포트> <상태 폴더>
# 상태 폴더의 파일로 응답을 정한다(요청마다 다시 읽는다):
#   response.json  POST /v1/systemone 응답 본문      status  HTTP 상태(기본 200)      delay  응답 전 대기(초)
#   models.json    GET /v1/models 응답 본문          models_status  모델 목록 HTTP 상태(기본 200)
# 받은 요청은 req-<n>.json(본문)·hdr-<n>.txt(헤더)로 남기고 count에 요청 수를 쓴다.
import http.server, json, os, sys, time

PORT, DIR = int(sys.argv[1]), sys.argv[2]

def read(name, default=None):
    p = os.path.join(DIR, name)
    if not os.path.exists(p):
        return default
    with open(p, encoding="utf-8") as f:
        return f.read()

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, body):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def record(self, body):
        n = int(read("count", "0").strip() or 0) + 1
        with open(os.path.join(DIR, "count"), "w") as f:
            f.write(str(n))
        with open(os.path.join(DIR, "req-%d.json" % n), "wb") as f:
            f.write(body)
        with open(os.path.join(DIR, "hdr-%d.txt" % n), "w") as f:
            f.write("".join("%s: %s\n" % (k, v) for k, v in self.headers.items()))

    def do_GET(self):
        if self.path.endswith("/v1/models"):
            self.reply(int(read("models_status", "200").strip()),
                       read("models.json", '{"models":[{"name":"jev-latest","description":"mock","release_date":"2026-10-14"}]}'))
        else:
            self.reply(404, '{"detail":"not found"}')

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        self.record(body)
        time.sleep(float(read("delay", "0").strip() or 0))
        if not self.path.endswith("/v1/systemone"):
            self.reply(404, '{"detail":"not found"}')
            return
        self.reply(int(read("status", "200").strip()), read("response.json", "{}"))

http.server.HTTPServer(("127.0.0.1", PORT), H).serve_forever()

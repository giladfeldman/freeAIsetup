"""Fake AI providers for testing the free-AI switch without any real AI service.

  /zen/v1/...     acts like OpenCode's free models after the free usage is used up: HTTP 429 FreeUsageLimitError
                  (OpenCode 2 reads this body as error type "provider.free-limit" and does not retry it)
  /backup/v1/...  acts like a working free backup account: streams a short answer
  /tired/v1/...   acts like a backup that is out of free requests: HTTP 429 rate limit (OpenCode 2 retries it)
  /gone/v1/...    acts like a model withdrawn since the setup tested it: HTTP 400 "Model is unavailable", as OpenCode's
                  server answered on 2026-12-22
Every request is appended to the log file given as the second argument (path, model), so a test can see
which provider each message went to.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18555
LOG = sys.argv[2] if len(sys.argv) > 2 else None


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json", extra=None):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802
        if "/models/user" in self.path:
            # OpenRouter's list of the models a key may use (OpenCode 2 asks it for the "openrouter" provider; a 404 or
            # 401 there leaves that provider without models on some calls): one paid model, one free one, in its shape
            def m(mid, price):
                return {"id": mid, "name": mid, "context_length": 131072, "pricing": {"prompt": price, "completion": price},
                        "architecture": {"input_modalities": ["text"], "output_modalities": ["text"]},
                        "top_provider": {"context_length": 131072, "max_completion_tokens": 16384},
                        "supported_parameters": ["tools", "tool_choice", "max_tokens", "temperature"]}
            return self._send(200, json.dumps({"data": [m("openai/gpt-4o-mini", "0.00000015"),
                                                        m("google/gemma-4-31b-it:free", "0")]}))
        if self.path.split("?")[0].endswith("/models"):
            return self._send(200, json.dumps({"data": [{"id": "glm-5.3-flash-free"}, {"id": "backup-free"}]}))
        self._send(404, "{}")

    def do_POST(self):  # noqa: N802
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) or b"{}"
        try:
            body = json.loads(raw)
        except Exception:
            body = {}
        if LOG:  # "second": the request carries the test's second message (case 2 counts only those)
            msgs = body.get("messages") if isinstance(body.get("messages"), list) else []
            system = " ".join(str(m.get("content")) for m in msgs if isinstance(m, dict) and m.get("role") == "system")
            with open(LOG, "a", encoding="utf-8") as f:  # "title": OpenCode asking for a chat title, not an answer
                f.write(json.dumps({"path": self.path, "model": body.get("model"),
                                    "auth": bool(self.headers.get("Authorization")),
                                    "tools": len(body.get("tools") or []),
                                    "second": b"SECOND-MSG-7Q" in raw, "third": b"THIRD-MSG-5R" in raw, "title": "title" in system[:400].lower(),
                                    "system": system[:120]}) + "\n")
        if self.path.startswith("/zen/"):
            return self._send(429, json.dumps({"type": "error", "error": {"type": "FreeUsageLimitError",
                              "message": "Free usage limit reached."}}), extra={"retry-after": "22583"})
        if self.path.startswith("/tired/"):
            return self._send(429, json.dumps({"error": {"message": "Rate limit exceeded: free-models-per-day",
                              "code": 429}}))
        if self.path.startswith("/gone/"):
            return self._send(400, json.dumps({"error": {"type": "server_error",
                              "message": "Upstream request failed: Model is unavailable."}}))
        # a working backup: a streamed chat completion
        model = body.get("model", "backup")
        chunks = [
            {"id": "x", "object": "chat.completion.chunk", "created": int(time.time()), "model": model,
             "choices": [{"index": 0, "delta": {"role": "assistant", "content": "BACKUP-ANSWER"}, "finish_reason": None}]},
            {"id": "x", "object": "chat.completion.chunk", "created": int(time.time()), "model": model,
             "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
             "usage": {"prompt_tokens": 5, "completion_tokens": 2, "total_tokens": 7}},
        ]
        if not body.get("stream"):
            return self._send(200, json.dumps({"id": "x", "object": "chat.completion", "created": int(time.time()),
                              "model": model, "choices": [{"index": 0, "message": {"role": "assistant",
                              "content": "BACKUP-ANSWER"}, "finish_reason": "stop"}],
                              "usage": {"prompt_tokens": 5, "completion_tokens": 2, "total_tokens": 7}}))
        text = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
        self._send(200, text, ctype="text/event-stream")


class Quiet(ThreadingHTTPServer):
    def handle_error(self, request, client_address):  # a client that hangs up when a test stops its server
        pass


if __name__ == "__main__":
    Quiet(("127.0.0.1", PORT), H).serve_forever()

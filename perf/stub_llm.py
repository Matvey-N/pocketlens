"""Stand-in for the Anthropic Messages API: fixed delay, one tool call, then an answer. For load tests only."""
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DELAY_SECONDS = 1.5


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        time.sleep(DELAY_SECONDS)
        last = request["messages"][-1]["content"]
        has_result = isinstance(last, list) and any(part.get("type") == "tool_result" for part in last)
        if has_result:
            content, stop = [{"type": "text", "text": "Stub answer."}], "end_turn"
        else:
            content = [{"type": "tool_use", "id": "tu1", "name": "get_spending_by_category",
                        "input": {"from": "2026-01-01", "to": "2026-12-31"}}]
            stop = "tool_use"
        body = json.dumps({"id": "msg", "type": "message", "role": "assistant", "content": content,
                           "stop_reason": stop, "usage": {"input_tokens": 1, "output_tokens": 1}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Server(ThreadingHTTPServer):
    request_queue_size = 256


if __name__ == "__main__":
    Server(("127.0.0.1", 9999), Handler).serve_forever()

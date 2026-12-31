"""A fake OpenAI-compatible server: the agent's calls stream a click on the button, words for the field, then an answer."""

import json
import logging
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOG = logging.getLogger("fake_holo")
EFFECT = sys.argv[2] if len(sys.argv) > 2 else "none"
STEPS = [
    # Hover takes a window that has not said what it is yet for a private one: a few seconds.
    ("wait", {"seconds": 5}),
    ("click", {"element": "the big Delete all button" if EFFECT == "delete" else "the big button", "x": 500, "y": 300}),
    ("write", {"element": "the big field", "x": 500, "y": 750, "text": "déjà vu", "mode": "replace"}),
    ("answer", {"content": "Clicked and written."}),
]
# Another test brings its own.
STEPS = json.loads(os.environ["STEPS"]) if "STEPS" in os.environ else STEPS
calls = {"agent": 0}
REPLIES = {
    # The confirmation of a click that deletes: refused, unless hover-run got --yes.
    "verdict": {"effect": EFFECT},
    "assess": {"evidence": "The button now reads Clicked.", "verdict": "supported"},
    "reading": {"traits": []},
}


def chunks(name: str, arguments: dict) -> list[dict]:
    text = json.dumps(arguments)
    call = {"index": 0, "id": "call_1", "type": "function", "function": {"name": name, "arguments": ""}}
    pieces = [text[i : i + 8] for i in range(0, len(text), 8)]
    out = [{"choices": [{"index": 0, "delta": {"role": "assistant", "tool_calls": [call]}}]}]
    out += [
        {"choices": [{"index": 0, "delta": {"tool_calls": [{"index": 0, "function": {"arguments": p}}]}}]}
        for p in pieces
    ]
    out.append({"choices": [{"index": 0, "delta": {}, "finish_reason": "tool_calls"}]})
    return out


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self) -> None:
        body = json.dumps({"data": [{"id": "holo4-27b-hover", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        tools = [t["function"]["name"] for t in request.get("tools", [])]
        LOG.info(
            "POST %s model=%s stream=%s tools=%s", self.path, request.get("model"), request.get("stream"), tools[:6]
        )
        if "click" in tools:
            calls["agent"] += 1
            LOG.info("told: %s", [m["content"] for m in request["messages"] if m["role"] == "tool"][-1:])
            events = chunks(*STEPS[min(calls["agent"], len(STEPS)) - 1])
        elif name := next((t for t in tools if t in REPLIES), None):
            events = chunks(name, REPLIES[name])
        else:
            events = [{"choices": [{"index": 0, "delta": {"content": "no"}, "finish_reason": "stop"}]}]
        if not request.get("stream"):
            delta = events[0]["choices"][0]["delta"]
            body = json.dumps(
                {
                    "choices": [
                        {
                            "index": 0,
                            "message": {"role": "assistant", "content": delta.get("content", "no")},
                            "finish_reason": "stop",
                        }
                    ]
                }
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        for event in [*events, "[DONE]"]:
            data = f"data: {event if isinstance(event, str) else json.dumps(event)}\n\n".encode()
            self.wfile.write(f"{len(data):x}\r\n".encode() + data + b"\r\n")
            self.wfile.flush()
        self.wfile.write(b"0\r\n\r\n")


def main() -> None:
    logging.basicConfig(level=logging.INFO, stream=sys.stderr, format="%(asctime)s %(message)s")
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()


if __name__ == "__main__":
    main()

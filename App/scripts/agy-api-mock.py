#!/usr/bin/env python3
"""Local Gemini endpoint for the Antigravity approval end-to-end test."""

import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


class GeminiMock(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        model = {"name": "models/gemini-3.1-pro-preview", "displayName": "Gemini 3.1 Pro",
                 "supportedGenerationMethods": ["generateContent"]}
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"models": [model]}).encode())

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        parts = [part for turn in request.get("contents", []) for part in turn.get("parts", [])]
        if any(part.get("functionResponse", {}).get("name") == "run_command" for part in parts):
            part = {"text": "Approval test complete."}
        else:
            tools = [tool["name"] for group in request.get("tools", []) for tool in group.get("functionDeclarations", [])]
            if "run_command" not in tools:
                self.send_error(400, "run_command is missing from the CLI request")
                return
            part = {"functionCall": {"name": "run_command", "args": {
                "CommandLine": "sleep 4", "toolSummary": "Approval test", "WaitMsBeforeAsync": 6000,
            }}}
        reply = {"candidates": [{"content": {"role": "model", "parts": [part]}, "finishReason": "STOP"}]}
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        self.wfile.write(("data: " + json.dumps(reply) + "\n\n").encode())


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", 0), GeminiMock) as server:
        Path(sys.argv[1]).write_text(str(server.server_port))
        server.serve_forever()

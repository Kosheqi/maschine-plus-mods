#!/usr/bin/env python3
"""Opens a Maschine project by its path, for the File page's project list (Maschine's scripts can only load
entries of the 10-item recent list). Runs on the Maschine+ and asks Maschine's own remote control server
(MCP, 127.0.0.1:3019) to load the project.

  open_project.py <project.mxprj> <result file> [--discard]

Writes one line to the result file: OK | UNSAVED (the open project has unsaved changes) | ERROR <text>
"""
import json, sys, urllib.request

URL = "http://127.0.0.1:3019/mcp"


def post(body, session=None, timeout=10):
    req = urllib.request.Request(URL, json.dumps(body).encode(), method="POST")
    req.add_header("Content-Type", "application/json")
    req.add_header("Accept", "application/json, text/event-stream")
    if session:
        req.add_header("Mcp-Session-Id", session)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        sid = r.headers.get("Mcp-Session-Id") or session
        data = r.read().decode()
    return sid, (json.loads(data) if data.strip() else None)


def call(session, tool, args, timeout=10):
    _, r = post({"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": tool, "arguments": args}},
                session, timeout)
    res = r.get("result", {})
    text = "".join(c.get("text", "") for c in res.get("content", []))
    if "error" in r or res.get("isError"):
        raise RuntimeError(text or r.get("error", {}).get("message", "failed"))
    return json.loads(text) if text.startswith("{") else text


def main():
    path, result = sys.argv[1], sys.argv[2]
    discard = "--discard" in sys.argv
    try:
        sid, _ = post({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                       "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                                  "clientInfo": {"name": "file-page", "version": "1"}}})
        post({"jsonrpc": "2.0", "method": "notifications/initialized"}, sid)
        if not discard and call(sid, "get_project", {}).get("modified"):
            msg = "UNSAVED"
        else:
            call(sid, "load_project", {"path": path, "discard_changes": discard}, timeout=300)
            msg = "OK"
    except Exception as e:
        msg = "ERROR " + str(e).replace("\n", " ")[:200]
    with open(result, "w") as f:
        f.write(msg + "\n")


if __name__ == "__main__":
    main()

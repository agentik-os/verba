#!/usr/bin/env python3
"""Isolated app-server peer. No network, account access, or commands from model output."""
import json
import os
import sys
import time

mode = os.environ.get("VERBA_CODEX_TEST", "normal")
for raw in sys.stdin:
    request = json.loads(raw)
    if mode.startswith("completion"):
        method = request.get("method")
        result = {}
        if method == "account/read":
            result = {"account": None if mode == "completion-signed-out" else {"type": "apiKey" if mode == "completion-api-key" else "chatgpt"}}
        if method == "config/read":
            result = {"config": {"mcp_servers": {"fixture.with-dots": {"command": "never-run"}}}}
        if method == "thread/start":
            p = request["params"]
            assert p["serviceTier"] == ("fast" if mode == "completion-fast-image" else "default")
            assert p["config"]["features.fast_mode"] == (mode == "completion-fast-image")
            assert p["ephemeral"] and p["sandbox"] == "read-only"
            assert p["config"]["mcp_servers"]["fixture.with-dots"]["enabled"] is False
            result = {"serviceTier": "priority" if mode == "completion-fast-image" else "default", "thread": {"id": "isolated-thread"}, "sandbox": {"type": "dangerFullAccess" if mode == "completion-unsafe" else "readOnly", "networkAccess": mode == "completion-network"}, "modelProvider": "openai", "instructionSources": ["AGENTS.md"] if mode == "completion-instructions" else []}
        if method == "turn/start":
            p = request["params"]
            assert p["input"][0] == {"type": "text", "text": "fixture"}
            if mode == "completion-fast-image":
                assert p["serviceTier"] == "fast" and p["effort"] == "medium"
                assert p["input"][1] == {"type": "image", "url": "data:image/png;base64,AQID"}
            else:
                assert len(p["input"]) == 1 and "serviceTier" not in p
            # The completion can precede its RPC response; it must survive buffering.
            items = [{"type": "agentMessage", "phase": "commentary", "text": "This must never be pasted."}]
            if mode != "completion-empty":
                items.append({"type": "agentMessage", "phase": "final_answer", "text": '{"summary":"Ready","proposedWriteActions":[]}'})
            for item in items:
                print(json.dumps({"method": "item/completed", "params": {"threadId": "isolated-thread", "item": item}}), flush=True)
            turn = {"status": "failed", "error": {"message": "Usage limit reached"}} if mode == "completion-quota" else {"status": "completed"}
            print(json.dumps({"method": "turn/completed", "params": {"threadId": "isolated-thread", "turn": turn}}), flush=True)
        if "id" in request:
            print(json.dumps({"id": request["id"], "result": result}), flush=True)
        continue
    if mode == "hang":
        time.sleep(30)
    if mode == "permission":
        print(json.dumps({"id": 99, "method": "item/commandExecution/requestApproval", "params": {}}), flush=True)
        time.sleep(30)
    if mode == "malformed":
        print("not json", flush=True)
        time.sleep(30)
    if mode == "stderr":
        sys.stderr.write("diagnostic " * 20000)
        sys.stderr.flush()
    # A notification preceding the response must remain available to nextEvent().
    response = (json.dumps({"method": "turn/completed", "params": {"sentinel": "notification"}}) + "\n"
                + json.dumps({"id": request["id"], "result": {"text": "Équipe prête", "secretRemoved": all(key not in os.environ for key in ["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_SQLITE_HOME"]), "home": os.environ.get("CODEX_HOME")}}, ensure_ascii=False) + "\n").encode()
    for i in range(0, len(response), 3):
        os.write(sys.stdout.fileno(), response[i:i + 3])

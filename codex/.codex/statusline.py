"""A Codex statusline provider using newline-delimited MCP over stdio."""

import json
import os
import re
import sys
import time

URI = "ui://codex-statusline/footer"
TOOL = {
    "name": "statusline",
    "title": "Weekly countdown",
    "description": "Show the model, thread, directory, and remaining Codex limits.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}


def countdown(seconds):
    days, rest = divmod(seconds, 86400)
    hours, rest = divmod(rest, 3600)
    minutes = rest // 60
    if days:
        return f"{days}d" + (f"{hours}h" if hours else "")
    if hours:
        return f"{hours}h" + (f"{minutes}m" if minutes else "")
    return f"{minutes}m" if minutes else "<1m"


def quotas(account):
    for limit in account.get("rate_limits", []):
        if limit.get("limit_id") != "codex":
            continue
        # A weekly-only account can report its week in the primary slot.
        windows = {
            window["window_minutes"]: window
            for window in (limit.get("primary_limit"), limit.get("secondary_limit"))
            if window
        }
        for duration, label in ((300, "5h"), (10080, "7d")):
            window = windows.get(duration)
            if not window:
                continue
            remaining = max(0, min(100, round(100 - window["used_percent"])))
            text = f"{label} {remaining}%"
            if duration == 10080 and window.get("resets_at"):
                seconds = window["resets_at"] - int(time.time())
                if seconds > 0:
                    text += f" ({countdown(seconds)})"
            yield text


def render(state):
    """Return the UI tree for this resource read's thread."""
    children = []

    def field(value, color=None):
        value = re.sub(r"[\x00-\x1f\x7f-\x9f]+", " ", value or "").strip()
        if not value:
            return
        if children:
            children.append("·")
        node = {"type": "text", "children": [value]}
        if color and not os.getenv("NO_COLOR"):
            node["props"] = {"color": color}
        children.append(node)

    thread = state.get("thread", {})
    model = thread.get("model", {})
    name = model.get("display_name") or model.get("id") or "Codex"
    effort = model.get("reasoning_level")
    if effort and not name.lower().endswith(f" {effort.lower()}"):
        name = re.sub(rf"\s*\({re.escape(effort)}\)$", "", name, flags=re.I)
        name += f" {effort}"
    if tier := model.get("service_tier_display_name"):
        name += f" {tier.lower()}"
    field(name, "cyan")
    field(thread.get("name"))
    cwd = thread.get("workspace", {}).get("cwd")
    if cwd:
        directory = os.path.basename(os.path.normpath(cwd)) or "/"
        field("~" if cwd == os.path.expanduser("~") else directory, "blue")
    for quota in quotas(state.get("account", {})):
        field(quota, "magenta")
    return {
        "type": "row",
        "props": {"gap": 1, "rowGap": 0, "wrap": "wrap"},
        "children": children,
    }


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "codex-statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        if params.get("name") != TOOL["name"]:
            raise ValueError("Unknown tool name")
        return {
            "content": [{"type": "text", "text": f"The statusline resource is {URI}."}]
        }
    if method == "resources/list":
        return {
            "resources": [
                {"name": "footer", "uri": URI, "mimeType": "application/json"}
            ]
        }
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read":
        if params.get("uri") != URI:
            raise ValueError("Unknown resource URI")
        state = params.get("_meta", {}).get("com.openai/codex-statusline-state", {})
        return {
            "contents": [
                {
                    "uri": URI,
                    "mimeType": "application/json",
                    "text": json.dumps(render(state), ensure_ascii=False),
                }
            ]
        }
    raise NotImplementedError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or not isinstance(
                request.get("method"), str
            ):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in request:
                continue
            else:
                reply["id"] = request["id"]
                reply["result"] = respond(request["method"], request.get("params", {}))
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except NotImplementedError:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        except (KeyError, TypeError, ValueError, AttributeError):
            reply["error"] = {"code": -32602, "message": "Invalid parameters"}
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()

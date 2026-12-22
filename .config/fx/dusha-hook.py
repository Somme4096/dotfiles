#!/usr/bin/env python3
"""Lightweight Dusha context injector and turn archiver for fx hooks.

Handles:
- UserPromptSubmit: ingests the user prompt into Dusha, fetches context
  injection, and returns it via hookSpecificOutput.additionalContext.
- Stop: archives last_assistant_message into Dusha.

Automatically skips when fx's active provider routes through Dusha proxy
(to avoid double-injecting / double-archiving).
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any

DEFAULT_URL = "http://127.0.0.1:8765"
DEFAULT_PROXY_PORT = 8766
DEFAULT_HARNESS = "fx"
DEFAULT_TIMEOUT = 5.0
COMPANION_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})


@dataclass(frozen=True, slots=True)
class Settings:
    url: str
    token: str
    proxy_port: int
    harness: str
    plugins: str
    route: str
    timeout: float


def _warn(message: str) -> None:
    print(f"[dusha] {message}", file=sys.stderr)


def _expand(value: str) -> Path:
    return Path(os.path.expandvars(os.path.expanduser(value)))


def _discover_config(env: dict[str, str]) -> Path | None:
    if explicit := env.get("DUSHA_CONFIG", "").strip():
        return _expand(explicit)
    if home := env.get("DUSHA_HOME", "").strip():
        return _expand(home) / "config.json"
    base = env.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    root = Path(base) / "dusha"
    if companion := env.get("DUSHA_COMPANION", "").strip():
        if not COMPANION_NAME.fullmatch(companion):
            raise ValueError(f"invalid DUSHA_COMPANION: {companion!r}")
        return root / companion / "config.json"
    if not root.is_dir():
        return None
    found = sorted(item / "config.json" for item in root.iterdir() if (item / "config.json").is_file())
    if len(found) == 1:
        return found[0]
    if len(found) > 1:
        names = ", ".join(item.parent.name for item in found)
        raise ValueError(f"several companions exist ({names}), set DUSHA_COMPANION, DUSHA_HOME, or DUSHA_URL")
    return None


def _connection_from_config(path: Path) -> tuple[str, str, int]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError(f"expected JSON object in {path}")
    host = raw.get("host", "127.0.0.1")
    host = host if isinstance(host, str) else "127.0.0.1"
    host = "127.0.0.1" if host in {"", "0.0.0.0", "::"} else host
    port = raw.get("port", 8765)
    port = port if isinstance(port, int) and not isinstance(port, bool) else 8765
    local = f"http://{f'[{host}]' if ':' in host else host}:{port}"
    proxy = raw.get("proxy") if isinstance(raw.get("proxy"), dict) else {}
    proxy_port = proxy.get("port", DEFAULT_PROXY_PORT)
    proxy_port = proxy_port if isinstance(proxy_port, int) and not isinstance(proxy_port, bool) else DEFAULT_PROXY_PORT
    server = proxy.get("server") if isinstance(proxy.get("server"), dict) else {}
    saved_url = server.get("url") if isinstance(server.get("url"), str) else ""
    saved_token = server.get("token") if isinstance(server.get("token"), str) else ""
    url = saved_url.strip().rstrip("/") or local
    token = saved_token
    if url == local and not token and isinstance(raw.get("api_token"), str):
        token = raw["api_token"]
    return url, token, proxy_port


def _parse_timeout(raw: str) -> float:
    try:
        value = float(raw.strip())
    except ValueError:
        return DEFAULT_TIMEOUT
    return value if value > 0 else DEFAULT_TIMEOUT


def _resolve_settings(env: dict[str, str]) -> Settings:
    proxy_port = DEFAULT_PROXY_PORT
    explicit_url = env.get("DUSHA_URL", "").strip().rstrip("/")
    if explicit_url:
        url = explicit_url
        token = env.get("DUSHA_TOKEN", "")
    else:
        url, token = DEFAULT_URL, ""
        config_path: Path | None = None
        try:
            config_path = _discover_config(env)
        except ValueError:
            if not env.get("DUSHA_TOKEN", "").strip():
                raise
        if config_path is not None and config_path.is_file():
            url, token, proxy_port = _connection_from_config(config_path)
        if explicit_token := env.get("DUSHA_TOKEN", "").strip():
            token = explicit_token
    harness = env.get("DUSHA_HARNESS", "").strip() or DEFAULT_HARNESS
    plugins = env.get("DUSHA_PLUGINS", "").strip()
    route = env.get("DUSHA_ROUTE", "").strip()
    timeout = _parse_timeout(env.get("DUSHA_TIMEOUT", ""))
    return Settings(
        url=url,
        token=token,
        proxy_port=proxy_port,
        harness=harness,
        plugins=plugins,
        route=route,
        timeout=timeout,
    )


def _uses_dusha_proxy(env: dict[str, str], proxy_port: int) -> bool:
    if env.get("DUSHA_HOOK_FORCE", "").strip() in {"1", "true", "yes"}:
        return False
    fx_home = Path(env.get("FX_HOME") or (Path.home() / ".fx"))
    settings_path = fx_home / "settings.json"
    if not settings_path.is_file():
        return False
    try:
        cfg = json.loads(settings_path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    if not isinstance(cfg, dict):
        return False
    active = (env.get("FX_PROVIDER") or cfg.get("provider") or "").strip()
    providers = cfg.get("providers")
    if not active or not isinstance(providers, dict):
        return False
    entry = providers.get(active)
    if not isinstance(entry, dict) or not isinstance(entry.get("base_url"), str):
        return False
    parsed = urllib.parse.urlsplit(entry["base_url"])
    return (parsed.hostname or "") in LOOPBACK_HOSTS and parsed.port == proxy_port


def _post_json(
    settings: Settings,
    path: str,
    payload: dict[str, Any],
    *,
    extra_headers: dict[str, str] | None = None,
) -> dict[str, Any]:
    headers = {"Content-Type": "application/json", "Accept": "application/json"}
    if settings.token:
        headers["X-Companion-Token"] = settings.token
    if extra_headers:
        headers.update(extra_headers)
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = urllib.request.Request(f"{settings.url}{path}", data=body, headers=headers, method="POST")
    with urllib.request.urlopen(request, timeout=settings.timeout) as response:
        data = json.loads(response.read().decode("utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"unexpected response from {path}")
    return data


def _conversation_id(event: dict[str, Any], env: dict[str, str]) -> str:
    if explicit := env.get("DUSHA_CONVERSATION_ID", "").strip():
        return explicit
    session_id = str(event.get("session_id") or "").strip()
    return f"fx:{session_id}" if session_id else "fx:default"


def _linux_proc_stat(pid: int) -> tuple[str, int, str] | None:
    try:
        raw = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
        left = raw.index("(")
        right = raw.rindex(")")
        comm = raw[left + 1 : right]
        fields = raw[right + 2 :].split()
        return comm, int(fields[1]), fields[19]
    except (OSError, ValueError, IndexError):
        return None


def _linux_boot_id() -> str:
    try:
        return Path("/proc/sys/kernel/random/boot_id").read_text(encoding="utf-8").strip().replace("-", "")[:8]
    except OSError:
        return ""


def _ps_proc_info(pid: int) -> tuple[str, int, str] | None:
    try:
        proc = subprocess.run(
            ["ps", "-o", "ppid=,lstart=,comm=", "-p", str(pid)],
            capture_output=True,
            text=True,
            check=False,
            timeout=1.0,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    line = proc.stdout.strip()
    if not line:
        return None
    match = re.match(r"^(\d+)\s+([A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d+\s+\d{2}:\d{2}:\d{2}\s+\d{4})\s+(.+)$", line)
    if not match:
        return None
    ppid = int(match.group(1))
    lstart = re.sub(r"\s+", "_", match.group(2).strip())
    comm = Path(match.group(3).strip()).name
    return comm, ppid, lstart


def _fx_process_instance() -> str:
    pid = os.getppid()
    use_proc = Path("/proc/self/stat").is_file()
    boot = _linux_boot_id() if use_proc else ""
    for _ in range(16):
        if pid <= 1:
            break
        info = _linux_proc_stat(pid) if use_proc else _ps_proc_info(pid)
        if info is None:
            break
        comm, ppid, started = info
        if comm == "fx":
            return f"p{boot}-{pid}-{started}" if boot else f"p{pid}-{started}"
        if ppid == pid:
            break
        pid = ppid
    return ""


def _external_id(role: str, event: dict[str, Any]) -> str:
    session_id = str(event.get("session_id") or "").strip()
    turn_id = event.get("fx_turn_id")
    if session_id and isinstance(turn_id, int) and not isinstance(turn_id, bool):
        instance = _fx_process_instance()
        if instance:
            return f"fx:{role}:{session_id}:{instance}:{turn_id}"
        return f"fx:{role}:{session_id}:{turn_id}"
    return ""


def _handle_prompt(event: dict[str, Any], settings: Settings, env: dict[str, str]) -> dict[str, Any]:
    prompt = str(event.get("prompt") or "").strip()
    if not prompt:
        return {}
    conversation_id = _conversation_id(event, env)
    ingest_body: dict[str, Any] = {
        "harness": settings.harness,
        "conversation_id": conversation_id,
        "role": "user",
        "content": prompt,
        "route": settings.route,
        "external_id": _external_id("user", event),
    }
    ingested = _post_json(settings, "/state/v1/messages", ingest_body)
    if ingested.get("duplicate"):
        return {}

    message_id = ingested.get("id")
    exclude = [message_id] if isinstance(message_id, int) and not isinstance(message_id, bool) else []
    context_body: dict[str, Any] = {
        "query": prompt,
        "harness": settings.harness,
        "conversation_id": conversation_id,
        "exclude_message_ids": exclude,
        "include_recent": False,
    }
    headers = {"X-Companion-Plugins": settings.plugins} if settings.plugins else None
    context = _post_json(settings, "/state/v1/context", context_body, extra_headers=headers)
    injection = str(context.get("injection") or "").strip()
    if not injection:
        return {}
    return {
        "hookSpecificOutput": {
            "hookEventName": "UserPromptSubmit",
            "additionalContext": injection,
        }
    }


def _handle_stop(event: dict[str, Any], settings: Settings, env: dict[str, str]) -> dict[str, Any]:
    if event.get("stop_hook_active"):
        return {}
    reply = str(event.get("last_assistant_message") or "").strip()
    if not reply:
        return {}
    conversation_id = _conversation_id(event, env)
    payload: dict[str, Any] = {
        "harness": settings.harness,
        "conversation_id": conversation_id,
        "role": "assistant",
        "content": reply,
        "route": settings.route,
        "external_id": _external_id("assistant", event),
    }
    _post_json(settings, "/state/v1/messages", payload)
    return {}


def run(event: dict[str, Any], env: dict[str, str] | None = None) -> dict[str, Any]:
    hook_event = str(event.get("hook_event_name") or "")
    if hook_event not in {"UserPromptSubmit", "Stop"}:
        return {}
    environ = dict(os.environ) if env is None else env
    settings = _resolve_settings(environ)
    if _uses_dusha_proxy(environ, settings.proxy_port):
        return {}
    if hook_event == "UserPromptSubmit":
        return _handle_prompt(event, settings, environ)
    return _handle_stop(event, settings, environ)


def main() -> int:
    raw = sys.stdin.read().strip()
    if not raw:
        print("{}")
        return 0
    try:
        event = json.loads(raw)
        output = run(event) if isinstance(event, dict) else {}
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as error:
        _warn(f"hook skipped: {error}")
        output = {}
    print(json.dumps(output, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

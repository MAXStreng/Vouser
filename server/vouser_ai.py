"""Server-only AI configuration, per-account metering and upstream adapter."""
import http.client
import ipaddress
import json
import os
import socket
import ssl
import tempfile
import threading
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from urllib.parse import urlsplit

LOCK = threading.Lock()
ZONE = timezone(timedelta(hours=8))
DEFAULT = dict(enabled=False, provider="", api="chat", base_url="", model="", daily_limit=20, api_key="")
SCHEMA = """
CREATE TABLE IF NOT EXISTS ai_usage (
    uid TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
    day TEXT NOT NULL,
    used INTEGER NOT NULL CHECK (used >= 0),
    PRIMARY KEY (uid, day)
);
"""


class Problem(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status = status
        self.payload = {"error": code, "message": message}


def require(condition, message):
    if not condition:
        raise Problem(400, "invalid_ai_request", message)


def endpoint(config):
    base = config["base_url"]
    try:
        url = urlsplit(base)
        valid = (url.scheme == "https" and url.hostname and not url.username and not url.password
                 and not url.query and not url.fragment and "@" not in url.netloc
                 and "\\" not in base and base.isascii() and not any(c.isspace() for c in base)
                 and (url.port is None or url.port > 0))
    except ValueError:
        valid = False
    require(valid, "请填写有效的 HTTPS 地址，不含密钥、查询参数或片段。")
    suffix = "/responses" if config["api"] == "responses" else "/chat/completions"
    path = url.path.rstrip("/")
    if not path.endswith(suffix):
        require(not path.endswith(("/responses", "/chat/completions")), "接口路径与选定格式不一致。")
        path += suffix
    return url, path


def settings(db_path, changes=None):
    # Atomic 0600 file outside the static admin directory. No key in SQLite or backups of user data.
    path = Path(db_path).resolve().parent / ".vouser-ai.json"
    with LOCK:
        try:
            config = json.loads(path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            config = DEFAULT.copy()
        if changes is None:
            return config
        new = {}
        for field, maximum in (("provider", 80), ("base_url", 1024), ("model", 200), ("api", 20)):
            value = changes.get(field)
            require(isinstance(value, str) and value.isprintable() and len(value) <= maximum, "配置字段格式错误。")
            new[field] = value.strip()
        new["base_url"] = new["base_url"].rstrip("/")
        new["enabled"] = changes.get("enabled")
        new["daily_limit"] = changes.get("daily_limit")
        require(type(new["enabled"]) is bool and new["api"] in ("chat", "responses"), "请选择服务状态和接口格式。")
        require(type(new["daily_limit"]) is int and 1 <= new["daily_limit"] <= 1000000, "每日次数需为 1 至 1000000 的整数。")
        if new["base_url"]:
            endpoint(new)
        key = changes.get("api_key", "")
        clear = changes.get("clear_key", False)
        require(type(clear) is bool and isinstance(key, str) and len(key) <= 4096 and
                all(32 < ord(c) < 127 for c in key) and not (clear and key), "密钥格式错误。")
        if not key and not clear and config["api_key"]:
            require(new["base_url"] == config["base_url"], "地址变化时请重新输入密钥，或停用并清除密钥。")
            key = config["api_key"]
        new["api_key"] = key
        require(not key or new["base_url"], "保存密钥前请先填写 API 地址。")
        require(not new["enabled"] or all(new.values()), "启用前请填写提供商、地址、模型及密钥。")
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                         prefix=".vouser-ai-", delete=False) as tmp:
            try:
                json.dump(new, tmp, ensure_ascii=False)
                tmp.flush()
                os.fsync(tmp.fileno())
            except Exception:
                tmp.close()
                os.unlink(tmp.name)
                raise
        try:
            os.replace(tmp.name, path)
        finally:
            Path(tmp.name).unlink(missing_ok=True)
        return new


def admin_config(db_path, changes=None):
    config = settings(db_path, changes)
    config["has_key"] = bool(config.pop("api_key"))
    return config


class PublicHTTPS(http.client.HTTPSConnection):
    """Resolve once and connect only to a public address, retaining TLS hostname verification."""
    def connect(self):
        for family, kind, proto, _, addr in socket.getaddrinfo(self.host, self.port, type=socket.SOCK_STREAM):
            ip = ipaddress.ip_address(addr[0])
            if not ip.is_global or ip.is_multicast:
                continue
            sock = socket.socket(family, kind, proto)
            sock.settimeout(self.timeout)
            try:
                sock.connect(addr)
            except OSError:
                sock.close()
                continue
            self.sock = self._context.wrap_socket(sock, server_hostname=self.host)
            return
        raise OSError("No reachable public endpoint")


def upstream(config, messages, search):
    url, path = endpoint(config)
    responses = config["api"] == "responses"
    payload = {"model": config["model"], "stream": False}
    if responses:
        payload.update(input=messages, store=False)
        if search:
            payload.update(tools=[{"type": "web_search"}], tool_choice="required")
    else:
        payload["messages"] = messages
    headers = {"Authorization": "Bearer " + config["api_key"], "Content-Type": "application/json"}
    with closing(PublicHTTPS(url.hostname, url.port, timeout=90, context=ssl.create_default_context())) as conn:
        conn.request("POST", path, json.dumps(payload, ensure_ascii=False).encode(), headers)
        result = conn.getresponse()
        if result.status != 200:
            raise Problem(502, "ai_upstream", "AI 提供商暂时无法响应，请稍后重试。")
        raw = result.read(4194305)
        if len(raw) > 4194304:
            raise ValueError("oversized response")
    data = json.loads(raw)
    links = []
    if responses:
        output = data["output"]
        if search and not any(i.get("type") == "web_search_call" and i.get("status") == "completed" for i in output):
            raise Problem(502, "ai_search_failed", "提供商未完成联网搜索。")
        parts = [p for i in output if i.get("type") == "message" for p in i["content"]]
        text = "".join(p.get("text", "") for p in parts)
        for part in parts:
            for note in part.get("annotations", []):
                link = note.get("url", "")
                if link.startswith(("https://", "http://")) and link not in links:
                    links.append(link)
    else:
        text = data["choices"][0]["message"]["content"]
    if not isinstance(text, str) or not text.strip() or config["api_key"] in text or any(config["api_key"] in u for u in links):
        raise ValueError("invalid reply")
    return {"text": text, "sources": links}


def validate(body, config):
    messages = body.get("messages")
    search = body.get("search", False)
    require(type(search) is bool and (not search or config["api"] == "responses"), "当前配置不支持联网搜索。")
    require(isinstance(messages, list) and 1 <= len(messages) <= 12, "请发送有效的对话。")
    for i, msg in enumerate(messages):
        require(isinstance(msg, dict) and set(msg) == {"role", "content"} and
                msg["role"] in (("system", "user") if i == 0 else ("user", "assistant")) and
                isinstance(msg["content"], str) and msg["content"].strip(), "消息格式无效。")
    require(messages[-1]["role"] == "user", "缺少用户问题。")
    return messages, search


def quota(used, limit):
    return {"daily_limit": limit, "used": used, "remaining": max(0, limit - used)}


def member_request(handler, db_path, get_conn, member_active, body=None):
    config = settings(db_path)
    limit = config["daily_limit"]
    with closing(get_conn()) as conn, conn:
        conn.execute("BEGIN IMMEDIATE")
        user, session = handler.authenticate(conn)
        if user is None or session is None:
            raise Problem(401, "session_revoked", "请重新登录。")
        if not member_active(user)[0]:
            raise Problem(403, "membership_required", "Vouser AI 需要有效的会员资格。")
        uid = user["uid"]
        day = datetime.now(ZONE).date().isoformat()
        row = conn.execute("SELECT used FROM ai_usage WHERE uid=? AND day=?", (uid, day)).fetchone()
        used = row["used"] if row else 0
        if body is None:
            return dict(quota(used, limit), enabled=config["enabled"], provider=config["provider"],
                        model=config["model"], search=config["api"] == "responses")
        if not config["enabled"]:
            raise Problem(503, "ai_disabled", "Vouser AI 暂未开启。")
        messages, search = validate(body, config)
        if used >= limit:
            problem = Problem(429, "ai_limit", "今日额度已用完，北京时间零点重置。")
            problem.payload.update(quota(used, limit))
            raise problem
        conn.execute("""INSERT INTO ai_usage(uid, day, used) VALUES (?, ?, 1)
                     ON CONFLICT(uid,day) DO UPDATE SET used=used+1""", (uid, day))
    # Never hold a write transaction while waiting on the model.
    try:
        reply = upstream(config, messages, search)
    except Exception as exc:
        with closing(get_conn()) as conn, conn:
            conn.execute("UPDATE ai_usage SET used=used-1 WHERE uid=? AND day=? AND used>0", (uid, day))
        if isinstance(exc, Problem):
            raise
        raise Problem(502, "ai_upstream", "AI 提供商连接失败或返回内容无效。") from None
    return dict(reply, **quota(used + 1, limit))


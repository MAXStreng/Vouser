#!/usr/bin/env python3
"""
Vouser Account, UID, 3-Device Session, Unique Username & Membership Backend API.
Zero external dependencies (Python 3 stdlib + SQLite WAL).
Listens on 0.0.0.0:8080 by default (override via VOUSER_PORT / VOUSER_DB).
"""
from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import secrets
import sqlite3
import string
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlparse

PORT = int(os.environ.get("VOUSER_PORT", "8080"))
HOST = os.environ.get("VOUSER_HOST", "0.0.0.0")
DB_PATH = os.environ.get("VOUSER_DB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "vouser.db"))
MAX_DEVICES_PER_UID = 3
USERNAME_REGEX = re.compile(r"^[A-Za-z0-9\u4e00-\u9fff]{1,8}$")

APPLE_CLIENT_ID = os.environ.get("VOUSER_APPLE_CLIENT_ID", "com.albertmc.vouser").strip() or "com.albertmc.vouser"
APPLE_STRICT_VERIFY = os.environ.get("VOUSER_APPLE_STRICT_VERIFY", "0").strip() == "1"

_DB_LOCK = threading.Lock()
_APPLE_JWKS_CACHE: dict[str, Any] = {"fetched_at": 0.0, "keys": []}


def _b64url_decode(segment: str) -> bytes:
    pad = "=" * ((4 - len(segment) % 4) % 4)
    return base64.urlsafe_b64decode(segment + pad)


def _der_len(length: int) -> bytes:
    if length < 0x80:
        return bytes([length])
    raw = length.to_bytes((length.bit_length() + 7) // 8, "big")
    return bytes([0x80 | len(raw)]) + raw


def _der_int(val_bytes: bytes) -> bytes:
    val = val_bytes.lstrip(b"\x00") or b"\x00"
    if val[0] & 0x80:
        val = b"\x00" + val
    return b"\x02" + _der_len(len(val)) + val


def _jwk_rsa_to_pem(n_b64: str, e_b64: str) -> bytes:
    """Convert RSA JWK (n, e) into an X.509 SubjectPublicKeyInfo PEM using pure stdlib."""
    n_der = _der_int(_b64url_decode(n_b64))
    e_der = _der_int(_b64url_decode(e_b64))
    rsa_seq = b"\x30" + _der_len(len(n_der) + len(e_der)) + n_der + e_der
    bit_str = b"\x03" + _der_len(len(rsa_seq) + 1) + b"\x00" + rsa_seq
    # rsaEncryption OID 1.2.840.113549.1.1.1 + NULL
    alg_id = b"\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00"
    spki = b"\x30" + _der_len(len(alg_id) + len(bit_str)) + alg_id + bit_str
    b64 = base64.encodebytes(spki).decode("ascii")
    return f"-----BEGIN PUBLIC KEY-----\n{b64}-----END PUBLIC KEY-----\n".encode("ascii")


def _fetch_apple_jwks() -> list[dict[str, Any]]:
    now = time.time()
    if _APPLE_JWKS_CACHE["keys"] and (now - _APPLE_JWKS_CACHE["fetched_at"] < 21_600):
        return _APPLE_JWKS_CACHE["keys"]
    req = urllib.request.Request("https://appleid.apple.com/auth/keys", headers={"Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=8) as r:
        data = json.loads(r.read().decode("utf-8"))
    keys = data.get("keys", [])
    if keys:
        _APPLE_JWKS_CACHE["keys"] = keys
        _APPLE_JWKS_CACHE["fetched_at"] = now
    return keys


def verify_apple_identity_token(identity_token: str, expected_sub: str | None = None,
                                expected_aud: str | None = None) -> tuple[dict[str, Any] | None, str | None]:
    """Verify Apple Sign In JWT claims and RS256 signature against Apple JWKS."""
    parts = identity_token.split(".")
    if len(parts) != 3:
        return None, "Apple 身份令牌格式无效。"
    try:
        header = json.loads(_b64url_decode(parts[0]).decode("utf-8"))
        claims = json.loads(_b64url_decode(parts[1]).decode("utf-8"))
        sig = _b64url_decode(parts[2])
    except Exception:
        return None, "无法解析 Apple 身份令牌。"

    if header.get("alg") != "RS256" or not header.get("kid"):
        return None, "不支持的 Apple 令牌签名算法。"
    if claims.get("iss") != "https://appleid.apple.com":
        return None, "Apple 令牌签发者不匹配。"
    aud_target = expected_aud or APPLE_CLIENT_ID
    aud = claims.get("aud")
    if isinstance(aud, list):
        if aud_target not in aud:
            return None, "Apple 令牌应用标识不匹配。"
    elif aud != aud_target:
        return None, "Apple 令牌应用标识不匹配。"
    if int(claims.get("exp", 0) or 0) <= int(time.time()):
        return None, "Apple 登录令牌已过期，请重新授权。"
    sub = str(claims.get("sub", "")).strip()
    if not sub:
        return None, "Apple 令牌缺少用户标识。"
    if expected_sub and sub != expected_sub:
        return None, "Apple 用户标识与令牌不一致。"

    try:
        jwks = _fetch_apple_jwks()
        jwk = next((k for k in jwks if k.get("kid") == header.get("kid")), None)
        if jwk is None:
            _APPLE_JWKS_CACHE["fetched_at"] = 0.0
            jwks = _fetch_apple_jwks()
            jwk = next((k for k in jwks if k.get("kid") == header.get("kid")), None)
        if jwk is None:
            return None, "未找到匹配的 Apple 公钥。"
        pem = _jwk_rsa_to_pem(jwk["n"], jwk["e"])
        signing_input = f"{parts[0]}.{parts[1]}".encode("ascii")
        with tempfile.TemporaryDirectory() as td:
            pub_path = os.path.join(td, "pub.pem")
            sig_path = os.path.join(td, "sig.bin")
            msg_path = os.path.join(td, "msg.bin")
            with open(pub_path, "wb") as f:
                f.write(pem)
            with open(sig_path, "wb") as f:
                f.write(sig)
            with open(msg_path, "wb") as f:
                f.write(signing_input)
            proc = subprocess.run(
                ["openssl", "dgst", "-sha256", "-verify", pub_path, "-signature", sig_path, msg_path],
                capture_output=True,
                text=True,
                timeout=6,
            )
            if proc.returncode != 0:
                return None, "Apple 令牌数字签名校验未通过。"
    except FileNotFoundError:
        return None, "服务端缺少 openssl 组件，无法校验 Apple 令牌签名。"
    except Exception:
        return None, "Apple 公钥验签失败，请稍后重试。"

    return claims, None


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def current_calendar_month() -> str:
    # Calendar month in UTC+8 (or server local time if TZ configured)
    return datetime.now(timezone(timedelta(hours=8))).strftime("%Y-%m")


def get_conn() -> sqlite3.Connection:
    conn = sqlite3.connect(DB_PATH, timeout=15, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL;")
    conn.execute("PRAGMA foreign_keys=ON;")
    return conn


def init_db() -> None:
    os.makedirs(os.path.dirname(os.path.abspath(DB_PATH)), exist_ok=True)
    with _DB_LOCK:
        conn = get_conn()
        try:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS users (
                    uid TEXT PRIMARY KEY,
                    provider TEXT NOT NULL,
                    provider_key TEXT NOT NULL UNIQUE,
                    account_identifier TEXT,
                    password_hash TEXT,
                    username TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    bio TEXT NOT NULL DEFAULT '',
                    last_username_change_month TEXT,
                    is_member INTEGER NOT NULL DEFAULT 0,
                    trial_used INTEGER NOT NULL DEFAULT 0,
                    membership_expires_at TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );

                CREATE TABLE IF NOT EXISTS sessions (
                    token TEXT PRIMARY KEY,
                    uid TEXT NOT NULL,
                    device_id TEXT NOT NULL,
                    device_name TEXT NOT NULL,
                    device_model TEXT NOT NULL,
                    os_version TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    last_active_at TEXT NOT NULL,
                    UNIQUE(uid, device_id),
                    FOREIGN KEY (uid) REFERENCES users(uid) ON DELETE CASCADE
                );

                CREATE INDEX IF NOT EXISTS idx_sessions_uid ON sessions(uid);
                """
            )
            conn.commit()
        finally:
            conn.close()


def hash_password(raw: str) -> str:
    salt = secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", raw.encode("utf-8"), salt.encode("utf-8"), 100_000).hex()
    return f"{salt}${digest}"


def verify_password(raw: str, stored: str | None) -> bool:
    if not stored or "$" not in stored:
        return False
    salt, expected = stored.split("$", 1)
    digest = hashlib.pbkdf2_hmac("sha256", raw.encode("utf-8"), salt.encode("utf-8"), 100_000).hex()
    return secrets.compare_digest(digest, expected)


def generate_unique_uid(conn: sqlite3.Connection) -> str:
    for _ in range(100):
        candidate = str(secrets.randbelow(90_000_000) + 10_000_000)
        row = conn.execute("SELECT 1 FROM users WHERE uid = ?", (candidate,)).fetchone()
        if row is None:
            return candidate
    raise RuntimeError("Failed to generate unique UID")


def generate_unique_default_username(conn: sqlite3.Connection) -> str:
    alphabet = string.ascii_uppercase + string.digits
    for _ in range(200):
        suffix = "".join(secrets.choice(alphabet) for _ in range(5))
        candidate = f"旅行者{suffix}"
        row = conn.execute("SELECT 1 FROM users WHERE username = ? COLLATE NOCASE", (candidate,)).fetchone()
        if row is None:
            return candidate
    raise RuntimeError("Failed to generate unique default username")


def serialize_devices(conn: sqlite3.Connection, uid: str, current_device_id: str | None = None) -> list[dict[str, Any]]:
    rows = conn.execute(
        """
        SELECT device_id, device_name, device_model, os_version, created_at, last_active_at
        FROM sessions
        WHERE uid = ?
        ORDER BY last_active_at DESC
        """,
        (uid,),
    ).fetchall()
    return [
        {
            "device_id": r["device_id"],
            "device_name": r["device_name"],
            "device_model": r["device_model"],
            "os_version": r["os_version"],
            "created_at": r["created_at"],
            "last_active_at": r["last_active_at"],
            "is_current": (current_device_id is not None and r["device_id"] == current_device_id),
        }
        for r in rows
    ]


def serialize_user(conn: sqlite3.Connection, user: sqlite3.Row, current_device_id: str | None = None) -> dict[str, Any]:
    return {
        "uid": user["uid"],
        "provider": user["provider"],
        "username": user["username"],
        "bio": user["bio"],
        "last_username_change_month": user["last_username_change_month"],
        "current_month": current_calendar_month(),
        "is_member": bool(user["is_member"]),
        "trial_used": bool(user["trial_used"]),
        "membership_expires_at": user["membership_expires_at"],
        "max_devices": MAX_DEVICES_PER_UID,
        "devices": serialize_devices(conn, user["uid"], current_device_id),
    }


def validate_username(name: str) -> tuple[bool, str | None]:
    if not name:
        return False, "用户名不能为空。"
    if len(name) > 8:
        return False, "用户名最多 8 个字符（每个中文字计 1 个字符）。"
    if not USERNAME_REGEX.match(name):
        return False, "用户名仅能包含中文字、英文字母与数字，不能包含任何符号或空格。"
    return True, None


class VouserHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args: Any) -> None:
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        print(f"[{ts}] {self.address_string()} {fmt % args}", flush=True)

    def send_json(self, status: int, payload: dict[str, Any]) -> None:
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.end_headers()
        self.wfile.write(raw)

    def read_json(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0 or length > 262_144:
            return {}
        raw = self.rfile.read(length)
        try:
            data = json.loads(raw.decode("utf-8"))
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def bearer_token(self) -> str | None:
        auth = self.headers.get("Authorization", "")
        if auth.lower().startswith("bearer "):
            token = auth[7:].strip()
            return token or None
        return None

    def authenticate(self, conn: sqlite3.Connection) -> tuple[sqlite3.Row | None, sqlite3.Row | None]:
        token = self.bearer_token()
        if not token:
            return None, None
        session = conn.execute("SELECT * FROM sessions WHERE token = ?", (token,)).fetchone()
        if session is None:
            return None, None
        user = conn.execute("SELECT * FROM users WHERE uid = ?", (session["uid"],)).fetchone()
        if user is None:
            return None, None
        conn.execute("UPDATE sessions SET last_active_at = ? WHERE token = ?", (utc_now_iso(), token))
        return user, session

    def do_OPTIONS(self) -> None:
        self.send_json(200, {"ok": True})

    def do_GET(self) -> None:
        path = urlparse(self.path).path.rstrip("/")
        if path == "/health" or path == "":
            self.send_json(200, {"ok": True, "service": "vouser-api", "time": utc_now_iso()})
            return

        if path == "/api/v1/auth/config":
            self.send_json(200, {
                "ok": True,
                "apple_strict_verify": APPLE_STRICT_VERIFY,
            })
            return

        if path == "/api/v1/user/me":
            with _DB_LOCK:
                conn = get_conn()
                try:
                    user, session = self.authenticate(conn)
                    if user is None or session is None:
                        self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效或已被其他设备踢出，请重新登录。"})
                        return
                    conn.commit()
                    self.send_json(200, {"ok": True, "user": serialize_user(conn, user, session["device_id"])})
                finally:
                    conn.close()
            return

        if path.startswith("/api/v1/maps/"):
            self.handle_map_proxy(urlparse(self.path))
            return

        self.send_json(404, {"error": "not_found"})

    def do_POST(self) -> None:
        path = urlparse(self.path).path.rstrip("/")
        body = self.read_json()

        if path == "/api/v1/auth/login":
            self.handle_auth_login(body)
            return
        if path == "/api/v1/user/profile":
            self.handle_update_profile(body)
            return
        if path == "/api/v1/user/devices/kick":
            self.handle_kick_device(body)
            return
        if path == "/api/v1/user/membership/activate":
            self.handle_activate_membership(body)
            return
        if path == "/api/v1/auth/logout":
            self.handle_logout()
            return

        self.send_json(404, {"error": "not_found"})

    def handle_auth_login(self, body: dict[str, Any]) -> None:
        provider = str(body.get("provider", "apple")).strip().lower()
        provider_user_id = str(body.get("provider_user_id", "")).strip()
        identity_token = str(body.get("identity_token", "")).strip()
        demo_fallback = bool(body.get("demo_fallback", False))
        account = str(body.get("account", "")).strip()
        password = str(body.get("password", "")).strip()
        device_id = str(body.get("device_id", "")).strip()
        device_name = str(body.get("device_name", "iPhone")).strip()[:64] or "iPhone"
        device_model = str(body.get("device_model", "iPhone")).strip()[:64] or "iPhone"
        os_version = str(body.get("os_version", "iOS")).strip()[:32] or "iOS"
        kick_device_id = str(body.get("kick_device_id", "")).strip() or None

        if provider not in {"apple", "account", "register"}:
            self.send_json(400, {"error": "invalid_provider", "message": "不支持的登录方式。"})
            return
        if not device_id:
            self.send_json(400, {"error": "missing_device_id", "message": "缺少设备标识。"})
            return

        if provider == "apple":
            if identity_token:
                claims, err = verify_apple_identity_token(identity_token, expected_sub=provider_user_id or None)
                if err or claims is None:
                    self.send_json(401, {"error": "invalid_apple_token", "message": err or "Apple 登录验证失败。"})
                    return
                provider_user_id = str(claims["sub"]).strip()
            elif APPLE_STRICT_VERIFY and not demo_fallback:
                self.send_json(401, {"error": "missing_apple_token", "message": "缺少 Apple 身份令牌，请在已签名客户端重试。"})
                return
            key_seed = provider_user_id or account or f"apple-demo-{device_id}"
            provider_key = f"apple:{key_seed}"
        else:
            if not account:
                self.send_json(400, {"error": "missing_account", "message": "请输入账号或邮箱。"})
                return
            provider_key = f"account:{account.lower()}"

        now = utc_now_iso()
        with _DB_LOCK:
            conn = get_conn()
            try:
                user = conn.execute("SELECT * FROM users WHERE provider_key = ?", (provider_key,)).fetchone()
                is_new_user = False

                if provider == "register":
                    if user is not None:
                        self.send_json(409, {"error": "account_exists", "message": "该账号已注册，请直接登录。"})
                        return
                    uid = generate_unique_uid(conn)
                    username = generate_unique_default_username(conn)
                    pw_hash = hash_password(password) if password else None
                    conn.execute(
                        """
                        INSERT INTO users (uid, provider, provider_key, account_identifier, password_hash, username, bio, created_at, updated_at)
                        VALUES (?, 'account', ?, ?, ?, ?, '', ?, ?)
                        """,
                        (uid, provider_key, account, pw_hash, username, now, now),
                    )
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    is_new_user = True
                elif user is None:
                    # First-time login (Apple ID / Account) creates user with unique UID + 旅行者xxxxx
                    uid = generate_unique_uid(conn)
                    username = generate_unique_default_username(conn)
                    pw_hash = hash_password(password) if (provider == "account" and password) else None
                    conn.execute(
                        """
                        INSERT INTO users (uid, provider, provider_key, account_identifier, password_hash, username, bio, created_at, updated_at)
                        VALUES (?, ?, ?, ?, ?, ?, '', ?, ?)
                        """,
                        (uid, provider, provider_key, account or provider_user_id, pw_hash, username, now, now),
                    )
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    is_new_user = True
                else:
                    if provider == "account" and user["password_hash"] and password:
                        if not verify_password(password, user["password_hash"]):
                            self.send_json(401, {"error": "invalid_credentials", "message": "账号或密码不正确。"})
                            return

                uid = user["uid"]
                existing_session = conn.execute(
                    "SELECT * FROM sessions WHERE uid = ? AND device_id = ?", (uid, device_id)
                ).fetchone()

                if existing_session is None:
                    active_sessions = conn.execute(
                        "SELECT * FROM sessions WHERE uid = ? ORDER BY last_active_at ASC", (uid,)
                    ).fetchall()
                    if len(active_sessions) >= MAX_DEVICES_PER_UID:
                        if kick_device_id:
                            deleted = conn.execute(
                                "DELETE FROM sessions WHERE uid = ? AND device_id = ?", (uid, kick_device_id)
                            ).rowcount
                            if deleted == 0:
                                self.send_json(
                                    409,
                                    {
                                        "error": "device_limit_reached",
                                        "message": "所选设备不存在，请重新选择需要踢出的设备。",
                                        "uid": uid,
                                        "max_devices": MAX_DEVICES_PER_UID,
                                        "devices": serialize_devices(conn, uid),
                                    },
                                )
                                return
                        else:
                            self.send_json(
                                409,
                                {
                                    "error": "device_limit_reached",
                                    "message": f"同一 UID 最多同时登录 {MAX_DEVICES_PER_UID} 台设备，请先踢出一部已登录设备。",
                                    "uid": uid,
                                    "max_devices": MAX_DEVICES_PER_UID,
                                    "devices": serialize_devices(conn, uid),
                                },
                            )
                            return

                    token = secrets.token_urlsafe(32)
                    conn.execute(
                        """
                        INSERT INTO sessions (token, uid, device_id, device_name, device_model, os_version, created_at, last_active_at)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        """,
                        (token, uid, device_id, device_name, device_model, os_version, now, now),
                    )
                else:
                    token = existing_session["token"]
                    conn.execute(
                        """
                        UPDATE sessions
                        SET device_name = ?, device_model = ?, os_version = ?, last_active_at = ?
                        WHERE token = ?
                        """,
                        (device_name, device_model, os_version, now, token),
                    )

                conn.commit()
                self.send_json(
                    200,
                    {
                        "ok": True,
                        "token": token,
                        "is_new_user": is_new_user,
                        "user": serialize_user(conn, user, device_id),
                    },
                )
            finally:
                conn.close()

    def handle_update_profile(self, body: dict[str, Any]) -> None:
        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return

                new_username = str(body.get("username", user["username"])).strip()
                new_bio = str(body.get("bio", user["bio"])).strip()[:160]
                now = utc_now_iso()
                month = current_calendar_month()

                username_changed = new_username != user["username"]
                last_month = user["last_username_change_month"]

                if username_changed:
                    ok, reason = validate_username(new_username)
                    if not ok:
                        self.send_json(400, {"error": "invalid_username", "message": reason})
                        return
                    if last_month == month:
                        self.send_json(
                            429,
                            {
                                "error": "username_monthly_limit",
                                "message": "用户名每个自然月仅可修改一次，请下个月再试。",
                            },
                        )
                        return
                    clash = conn.execute(
                        "SELECT uid FROM users WHERE username = ? COLLATE NOCASE AND uid != ?",
                        (new_username, user["uid"]),
                    ).fetchone()
                    if clash is not None:
                        self.send_json(
                            409,
                            {"error": "username_taken", "message": "该用户名已被其他用户占用，请更换一个。"},
                        )
                        return
                    last_month = month

                conn.execute(
                    """
                    UPDATE users
                    SET username = ?, bio = ?, last_username_change_month = ?, updated_at = ?
                    WHERE uid = ?
                    """,
                    (new_username, new_bio, last_month, now, user["uid"]),
                )
                conn.commit()
                updated = conn.execute("SELECT * FROM users WHERE uid = ?", (user["uid"],)).fetchone()
                self.send_json(200, {"ok": True, "user": serialize_user(conn, updated, session["device_id"])})
            finally:
                conn.close()

    def handle_kick_device(self, body: dict[str, Any]) -> None:
        target_device_id = str(body.get("device_id", "")).strip()
        if not target_device_id:
            self.send_json(400, {"error": "missing_device_id", "message": "缺少目标设备 ID。"})
            return

        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                conn.execute(
                    "DELETE FROM sessions WHERE uid = ? AND device_id = ?",
                    (user["uid"], target_device_id),
                )
                conn.commit()
                self.send_json(200, {"ok": True, "user": serialize_user(conn, user, session["device_id"])})
            finally:
                conn.close()

    def handle_activate_membership(self, body: dict[str, Any]) -> None:
        days = int(body.get("days", 3) or 3)
        days = max(1, min(days, 3650))
        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                expires = (datetime.now(timezone.utc) + timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
                conn.execute(
                    """
                    UPDATE users
                    SET is_member = 1, trial_used = 1, membership_expires_at = ?, updated_at = ?
                    WHERE uid = ?
                    """,
                    (expires, utc_now_iso(), user["uid"]),
                )
                conn.commit()
                updated = conn.execute("SELECT * FROM users WHERE uid = ?", (user["uid"],)).fetchone()
                self.send_json(200, {"ok": True, "user": serialize_user(conn, updated, session["device_id"])})
            finally:
                conn.close()

    def handle_map_proxy(self, parsed: Any) -> None:
        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                if not bool(user["is_member"]):
                    self.send_json(403, {"error": "membership_required", "message": "Vouser 配置为会员专属功能。"})
                    return
                conn.commit()
            finally:
                conn.close()

        raw_path = parsed.path
        incoming_params = [(k, v) for k, v in parse_qsl(parsed.query, keep_blank_values=True)
                           if k.lower() not in {"key", "apikey"}]

        upstream_url: str | None = None
        if raw_path.startswith("/api/v1/maps/amap/"):
            sub = raw_path[len("/api/v1/maps/amap"):]
            allowed_amap = {
                "/v3/place/text",
                "/v3/geocode/regeo",
                "/v3/direction/driving",
                "/v3/direction/walking",
                "/v5/direction/driving",
                "/v5/direction/walking",
                "/v5/direction/transit/integrated",
            }
            if sub not in allowed_amap:
                self.send_json(404, {"error": "disallowed_map_path"})
                return
            api_key = os.environ.get("VOUSER_AMAP_WEB_KEY", "").strip()
            if not api_key:
                self.send_json(503, {"error": "key_not_configured", "message": "服务端未配置高德密钥。"})
                return
            qs = urlencode([("key", api_key)] + incoming_params)
            upstream_url = f"https://restapi.amap.com{sub}?{qs}"
        elif raw_path.startswith("/api/v1/maps/tomtom/"):
            sub = raw_path[len("/api/v1/maps/tomtom"):]
            if not (sub.startswith("/search/2/") or sub.startswith("/routing/1/calculateRoute/")) or ".." in sub:
                self.send_json(404, {"error": "disallowed_map_path"})
                return
            api_key = os.environ.get("VOUSER_TOMTOM_KEY", "").strip()
            if not api_key:
                self.send_json(503, {"error": "key_not_configured", "message": "服务端未配置 TomTom 密钥。"})
                return
            qs = urlencode([("key", api_key)] + incoming_params)
            upstream_url = f"https://api.tomtom.com{sub}?{qs}"
        elif raw_path == "/api/v1/maps/here/v8/routes":
            api_key = os.environ.get("VOUSER_HERE_TRANSIT_KEY", "").strip()
            if not api_key:
                self.send_json(503, {"error": "key_not_configured", "message": "服务端未配置 HERE 密钥。"})
                return
            qs = urlencode(incoming_params + [("apiKey", api_key)])
            upstream_url = f"https://transit.router.hereapi.com/v8/routes?{qs}"
        else:
            self.send_json(404, {"error": "unknown_map_provider"})
            return

        req = urllib.request.Request(upstream_url, headers={"Accept": "application/json", "User-Agent": "VouserProxy/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=12) as resp:
                payload = resp.read()
                ctype = resp.headers.get("Content-Type", "application/json; charset=utf-8")
                self.send_response(resp.status)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
        except urllib.error.HTTPError as e:
            body = e.read()[:2048]
            self.send_response(e.code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except Exception:
            self.send_json(502, {"error": "upstream_unavailable", "message": "地图上游服务连接失败。"})

    def handle_logout(self) -> None:
        token = self.bearer_token()
        if token:
            with _DB_LOCK:
                conn = get_conn()
                try:
                    conn.execute("DELETE FROM sessions WHERE token = ?", (token,))
                    conn.commit()
                finally:
                    conn.close()
        self.send_json(200, {"ok": True})


def run_server(host: str = HOST, port: int = PORT) -> None:
    init_db()
    server = ThreadingHTTPServer((host, port), VouserHandler)
    print(f"Vouser API listening on http://{host}:{port} (DB: {DB_PATH})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    run_server()

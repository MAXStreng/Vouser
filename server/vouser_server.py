#!/usr/bin/env python3
"""
Vouser Account, UID, 3-Device Session, Unique Username & Membership Backend API.
Zero external dependencies (Python 3 stdlib + SQLite WAL).
Listens on 0.0.0.0:8080 by default (override via VOUSER_PORT / VOUSER_DB).
"""
from __future__ import annotations

import base64
import vouser_ai
import vouser_companions
import hashlib
import hmac
import json
import os
import re
import secrets
import smtplib
import sqlite3
import ssl
import string
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, parse_qsl, quote, urlencode, urlparse

PORT = int(os.environ.get("VOUSER_PORT", "8080"))
HOST = os.environ.get("VOUSER_HOST", "0.0.0.0")
DB_PATH = os.environ.get("VOUSER_DB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "vouser.db"))
MAX_DEVICES_PER_UID = 3
USERNAME_REGEX = re.compile(r"^[A-Za-z0-9\u4e00-\u9fff]{1,8}$")
EMAIL_REGEX = re.compile(r"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$")
MIN_PASSWORD_LEN = 6

APPLE_CLIENT_ID = os.environ.get("VOUSER_APPLE_CLIENT_ID", "com.albertmc.vouser").strip() or "com.albertmc.vouser"
APPLE_STRICT_VERIFY = os.environ.get("VOUSER_APPLE_STRICT_VERIFY", "0").strip() == "1"

MIN_CLIENT_BUILD = int(os.environ.get("VOUSER_MIN_BUILD", "44") or "44")
MIN_CLIENT_VERSION = os.environ.get("VOUSER_MIN_VERSION", "1.0.0").strip() or "1.0.0"
UPDATE_MESSAGE = (
    os.environ.get("VOUSER_UPDATE_MESSAGE", "").strip()
    or f"当前版本已停用，请更新至 Vouser {MIN_CLIENT_VERSION} 及以上版本后继续使用。"
)
UPDATE_URL = os.environ.get("VOUSER_UPDATE_URL", "").strip()
CLIENT_BUILD_UA_REGEX = re.compile(r"\bVouser/(\d+)\b", re.IGNORECASE)

ADMIN_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "admin")
ADMIN_TOKEN_TTL = 86_400
_ADMIN_TOKENS: dict[str, float] = {}
_RUNTIME_POLICY_CACHE: dict[str, Any] = {}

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
                                expected_aud: str | None = None,
                                client_bundle_id: str | None = None) -> tuple[dict[str, Any] | None, str | None]:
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
    allowed_auds = {a.strip() for a in (expected_aud or APPLE_CLIENT_ID).split(",") if a.strip()}
    if not APPLE_STRICT_VERIFY and client_bundle_id and client_bundle_id.strip():
        allowed_auds.add(client_bundle_id.strip())
    aud = claims.get("aud")
    if isinstance(aud, list):
        if not any(a in allowed_auds for a in aud):
            return None, "Apple 令牌应用标识不匹配。"
    elif aud not in allowed_auds:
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
                    membership_plan TEXT NOT NULL DEFAULT 'free',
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

                CREATE TABLE IF NOT EXISTS email_codes (
                    email TEXT NOT NULL,
                    purpose TEXT NOT NULL,
                    code_hash TEXT NOT NULL,
                    expires_at INTEGER NOT NULL,
                    created_at INTEGER NOT NULL,
                    PRIMARY KEY (email, purpose)
                );

                CREATE TABLE IF NOT EXISTS server_settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                """
            )
            conn.executescript(vouser_ai.SCHEMA)
            conn.executescript(vouser_companions.SCHEMA)
            cols = {row["name"] for row in conn.execute("PRAGMA table_info(users)").fetchall()}
            if "membership_plan" not in cols:
                conn.execute("ALTER TABLE users ADD COLUMN membership_plan TEXT NOT NULL DEFAULT 'free'")
                conn.execute("UPDATE users SET membership_plan = 'trial' WHERE is_member = 1 AND membership_plan = 'free'")
            conn.commit()
        finally:
            conn.close()
    _refresh_runtime_policy_cache()


def _refresh_runtime_policy_cache() -> dict[str, Any]:
    global _RUNTIME_POLICY_CACHE
    policy = {
        "min_build": MIN_CLIENT_BUILD,
        "min_version": MIN_CLIENT_VERSION,
        "update_message": UPDATE_MESSAGE,
        "update_url": UPDATE_URL,
    }
    try:
        with _DB_LOCK:
            conn = get_conn()
            try:
                rows = conn.execute("SELECT key, value FROM server_settings").fetchall()
                stored = {r["key"]: r["value"] for r in rows}
            finally:
                conn.close()
        if "min_build" in stored and str(stored["min_build"]).isdigit():
            policy["min_build"] = int(stored["min_build"])
        if "min_version" in stored and stored["min_version"].strip():
            policy["min_version"] = stored["min_version"].strip()
        if "update_message" in stored and stored["update_message"].strip():
            policy["update_message"] = stored["update_message"].strip()
        if "update_url" in stored:
            policy["update_url"] = stored["update_url"].strip()
    except Exception:
        pass
    _RUNTIME_POLICY_CACHE = policy
    return policy


def get_runtime_version_policy() -> dict[str, Any]:
    if not _RUNTIME_POLICY_CACHE:
        return _refresh_runtime_policy_cache()
    return dict(_RUNTIME_POLICY_CACHE)


def save_runtime_version_policy(min_build: int, min_version: str, update_message: str, update_url: str) -> dict[str, Any]:
    now = utc_now_iso()
    items = [
        ("min_build", str(max(0, min_build))),
        ("min_version", min_version.strip() or MIN_CLIENT_VERSION),
        ("update_message", update_message.strip() or f"当前版本已停用，请更新至 Vouser {min_version.strip() or MIN_CLIENT_VERSION} 及以上版本后继续使用。"),
        ("update_url", update_url.strip()),
    ]
    with _DB_LOCK:
        conn = get_conn()
        try:
            for k, v in items:
                conn.execute(
                    "INSERT OR REPLACE INTO server_settings (key, value, updated_at) VALUES (?, ?, ?)",
                    (k, v, now),
                )
            conn.commit()
        finally:
            conn.close()
    return _refresh_runtime_policy_cache()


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


def is_user_member_active(user: sqlite3.Row) -> tuple[bool, str]:
    plan = str(user["membership_plan"] or "free").strip().lower() if "membership_plan" in user.keys() else "free"
    if not bool(user["is_member"]):
        return False, "free"
    if plan == "lifetime":
        return True, "lifetime"
    exp = user["membership_expires_at"]
    if exp:
        try:
            parsed = datetime.strptime(exp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
            if datetime.now(timezone.utc) >= parsed:
                return False, "free"
        except Exception:
            pass
    return True, (plan if plan != "free" else "trial")


def serialize_user(conn: sqlite3.Connection, user: sqlite3.Row, current_device_id: str | None = None) -> dict[str, Any]:
    active, plan = is_user_member_active(user)
    return {
        "uid": user["uid"],
        "provider": user["provider"],
        "username": user["username"],
        "bio": user["bio"],
        "last_username_change_month": user["last_username_change_month"],
        "current_month": current_calendar_month(),
        "is_member": active,
        "membership_plan": plan,
        "is_lifetime": (active and plan == "lifetime"),
        "trial_used": bool(user["trial_used"]),
        "membership_expires_at": None if plan == "lifetime" else (user["membership_expires_at"] if active else None),
        "max_devices": MAX_DEVICES_PER_UID,
        "devices": serialize_devices(conn, user["uid"], current_device_id),
    }


def validate_email(email: str) -> tuple[bool, str | None]:
    clean = email.strip().lower()
    if not clean:
        return False, "请输入邮箱地址。"
    if len(clean) > 120 or not EMAIL_REGEX.match(clean):
        return False, "请输入有效的邮箱地址（例如 name@example.com）。"
    return True, None


def validate_password(raw: str) -> tuple[bool, str | None]:
    if not raw:
        return False, "请输入密码。"
    if len(raw) < MIN_PASSWORD_LEN:
        return False, f"密码长度至少需要 {MIN_PASSWORD_LEN} 位。"
    if len(raw) > 128:
        return False, "密码长度不能超过 128 位。"
    return True, None


TEMPLATE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "email_templates")


def build_verification_template_data(code: str, purpose: str) -> tuple[str, str, dict[str, str]]:
    """Return (subject, plain_text, template_data) with pure-ASCII-letter keys for Aliyun DirectMail."""
    if purpose == "reset":
        subject = "Vouser 重置密码验证码"
        badge = "密码安全"
        headline = "重置你的 Vouser 密码"
        desc = "你正在申请重置 Vouser 账号密码。请在 App 验证页面依次输入下方 6 位数字验证码以继续操作。"
        plain = f"您正在重置 Vouser 账号密码，验证码为：{code}（10 分钟内有效）。如非本人操作请忽略此邮件。"
    elif purpose == "register":
        subject = "Vouser 注册验证码"
        badge = "新账号注册"
        headline = "验证你的注册邮箱"
        desc = "欢迎加入 Vouser。请在 App 注册页面依次输入下方 6 位数字验证码，完成邮箱验证。"
        plain = f"您正在注册 Vouser 账号，验证码为：{code}（10 分钟内有效）。如非本人操作请忽略此邮件。"
    else:
        subject = "Vouser 邮箱验证码"
        badge = "安全验证"
        headline = "验证你的邮箱地址"
        desc = "感谢使用 Vouser。请在 App 验证页面依次输入下方 6 位数字验证码，完成本次身份确认。"
        plain = f"您的 Vouser 验证码为：{code}（10 分钟内有效）。如非本人操作请忽略此邮件。"

    padded = (code + "      ")[:6]
    now_cn = datetime.now(timezone(timedelta(hours=8)))
    data = {
        "badgeText": badge,
        "headline": headline,
        "description": desc,
        "digitA": padded[0],
        "digitB": padded[1],
        "digitC": padded[2],
        "digitD": padded[3],
        "digitE": padded[4],
        "digitF": padded[5],
        "expireMinutes": "10",
        "code": code,
        "sentTime": now_cn.strftime("%Y-%m-%d %H:%M UTC+8"),
        "year": str(now_cn.year),
    }
    return subject, plain, data


def render_verification_email_html(code: str, purpose: str) -> tuple[str, str, str]:
    """Return (subject, plain_text, html_body) for 6-digit verification emails."""
    subject, plain, data = build_verification_template_data(code, purpose)

    digit_cells = []
    for idx, ch in enumerate(code[:6]):
        pad_left = "0" if idx == 0 else "7px"
        cell = (
            f'<td style="padding-left:{pad_left};">'
            f'<div style="width:44px;height:54px;line-height:54px;text-align:center;'
            f'background-color:#FFFFFF;border-radius:12px;border:1.5px solid #EAB308;'
            f'border-bottom:3px solid #D99B06;box-shadow:0 4px 10px rgba(234,179,8,0.18);'
            f'font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;'
            f'font-size:24px;font-weight:800;color:#6E44E8;">{ch}</div></td>'
        )
        digit_cells.append(cell)

    tpl_path = os.path.join(TEMPLATE_DIR, "verification_code.html")
    if os.path.isfile(tpl_path):
        with open(tpl_path, "r", encoding="utf-8") as f:
            html = f.read()
        html = (
            html.replace("{{SUBJECT}}", subject)
            .replace("{{BADGE_TEXT}}", data["badgeText"])
            .replace("{{HEADLINE}}", data["headline"])
            .replace("{{DESCRIPTION}}", data["description"])
            .replace("{{DIGIT_CELLS}}", "".join(digit_cells))
            .replace("{{EXPIRE_MINUTES}}", data["expireMinutes"])
            .replace("{{CODE}}", data["code"])
            .replace("{{SENT_TIME}}", data["sentTime"])
            .replace("{{YEAR}}", data["year"])
        )
    else:
        html = f"<html><body><h2>{data['headline']}</h2><p>{plain}</p></body></html>"
    return subject, plain, html


def _aliyun_percent_encode(val: str) -> str:
    return urllib.parse.quote(str(val), safe="-_.~")


def send_aliyun_dm_template(to_email: str, code: str, purpose: str) -> tuple[bool, str | None]:
    ak_id = os.environ.get("VOUSER_ALIYUN_DM_ACCESS_KEY_ID", "").strip()
    ak_secret = os.environ.get("VOUSER_ALIYUN_DM_ACCESS_KEY_SECRET", "").strip()
    account = os.environ.get("VOUSER_ALIYUN_DM_ACCOUNT", "").strip() or os.environ.get("VOUSER_SMTP_USER", "").strip()
    template_id = os.environ.get("VOUSER_ALIYUN_DM_TEMPLATE_ID", "").strip()
    from_alias = os.environ.get("VOUSER_ALIYUN_DM_FROM_ALIAS", "Vouser").strip() or "Vouser"
    endpoint = os.environ.get("VOUSER_ALIYUN_DM_ENDPOINT", "https://dm.aliyuncs.com/").strip() or "https://dm.aliyuncs.com/"
    if not (ak_id and ak_secret and account and template_id):
        return False, None

    _, _, template_data = build_verification_template_data(code, purpose)
    template_payload = json.dumps(
        {"TemplateId": template_id, "TemplateData": template_data},
        ensure_ascii=False,
        separators=(",", ":"),
    )
    params: dict[str, str] = {
        "Action": "SingleSendMail",
        "Version": "2015-11-23",
        "Format": "JSON",
        "AccessKeyId": ak_id,
        "SignatureMethod": "HMAC-SHA1",
        "SignatureVersion": "1.0",
        "SignatureNonce": secrets.token_hex(16),
        "Timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "AccountName": account,
        "AddressType": "1",
        "ReplyToAddress": "false",
        "ToAddress": to_email,
        "FromAlias": from_alias,
        "Template": template_payload,
    }
    canonical = "&".join(
        f"{_aliyun_percent_encode(k)}={_aliyun_percent_encode(params[k])}"
        for k in sorted(params.keys())
    )
    string_to_sign = f"POST&%2F&{_aliyun_percent_encode(canonical)}"
    sig = base64.b64encode(
        hmac.new((ak_secret + "&").encode("utf-8"), string_to_sign.encode("utf-8"), hashlib.sha1).digest()
    ).decode("utf-8")
    params["Signature"] = sig
    body = urlencode(params).encode("utf-8")
    req = urllib.request.Request(
        endpoint,
        data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded; charset=utf-8"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            resp.read()
        return True, None
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")[:400]
        print(f"[ALIYUN DM HTTP {exc.code}] {err_body}", flush=True)
        return False, "阿里云邮件模板发送失败，请检查 AccessKey 与模板审核状态。"
    except Exception as exc:
        print(f"[ALIYUN DM ERROR] {type(exc).__name__}: {exc}", flush=True)
        return False, "阿里云邮件服务连接失败，请稍后重试。"


def send_smtp_code(to_email: str, code: str, purpose: str) -> tuple[bool, str | None]:
    if (
        os.environ.get("VOUSER_ALIYUN_DM_ACCESS_KEY_ID", "").strip()
        and os.environ.get("VOUSER_ALIYUN_DM_ACCESS_KEY_SECRET", "").strip()
        and os.environ.get("VOUSER_ALIYUN_DM_TEMPLATE_ID", "").strip()
    ):
        return send_aliyun_dm_template(to_email, code, purpose)

    host = os.environ.get("VOUSER_SMTP_HOST", "").strip()
    port = int(os.environ.get("VOUSER_SMTP_PORT", "465") or "465")
    user = os.environ.get("VOUSER_SMTP_USER", "").strip()
    passwd = os.environ.get("VOUSER_SMTP_PASS", "").strip()
    sender = os.environ.get("VOUSER_SMTP_FROM", "").strip() or user
    if not host or not user or not passwd:
        return False, "服务端尚未配置邮件服务（阿里云 DirectMail 或 SMTP），暂不支持发送邮箱验证码。"
    subject, plain_text, html_body = render_verification_email_html(code, purpose)
    msg = EmailMessage()
    msg["From"] = sender
    msg["To"] = to_email
    msg["Subject"] = subject
    msg.set_content(plain_text)
    msg.add_alternative(html_body, subtype="html")
    try:
        if port == 465:
            with smtplib.SMTP_SSL(host, port, context=ssl.create_default_context(), timeout=10) as smtp:
                smtp.login(user, passwd)
                smtp.sendmail(user, [to_email], msg.as_string())
        else:
            with smtplib.SMTP(host, port, timeout=10) as smtp:
                smtp.starttls(context=ssl.create_default_context())
                smtp.login(user, passwd)
                smtp.sendmail(user, [to_email], msg.as_string())
        return True, None
    except Exception as exc:
        print(f"[SMTP ERROR] {type(exc).__name__}: {exc}", flush=True)
        return False, "邮件发送失败，请检查 SMTP 配置或稍后重试。"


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
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Admin-Token, X-Vouser-Build, X-Vouser-Version")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.end_headers()
        self.wfile.write(raw)

    def read_json(self, maximum: int = 262_144) -> dict[str, Any]:
        try:
            length = int(self.headers.get("Content-Length", "0") or "0")
        except ValueError:
            return {}
        if length <= 0 or length > maximum:
            if length > maximum:
                self.close_connection = True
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

    def extract_client_build(self) -> int | None:
        raw_header = (self.headers.get("X-Vouser-Build") or "").strip()
        if raw_header.isdigit():
            return int(raw_header)
        ua = self.headers.get("User-Agent") or ""
        match = CLIENT_BUILD_UA_REGEX.search(ua)
        if match:
            try:
                return int(match.group(1))
            except ValueError:
                return None
        return None

    def extract_client_version(self) -> str | None:
        raw_header = (self.headers.get("X-Vouser-Version") or "").strip()
        if raw_header:
            return raw_header
        return None

    @staticmethod
    def parse_semver(raw: str | None) -> tuple[int, int, int] | None:
        cleaned = (raw or "").strip()
        if not cleaned:
            return None
        parts = cleaned.split(".")
        nums: list[int] = []
        for p in parts:
            digits = p.strip()
            if not digits.isdigit():
                return None
            nums.append(int(digits))
        while len(nums) < 3:
            nums.append(0)
        return (nums[0], nums[1], nums[2])

    def reject_if_outdated_client(self, path: str) -> bool:
        policy = get_runtime_version_policy()
        min_build = int(policy.get("min_build", 0) or 0)
        min_ver_raw = (policy.get("min_version") or "").strip()
        min_ver = self.parse_semver(min_ver_raw)
        if min_build <= 0 and min_ver is None:
            return False

        client_build = self.extract_client_build()
        client_ver = self.parse_semver(self.extract_client_version())

        if client_ver is not None and min_ver is not None:
            if client_ver > min_ver:
                return False
            if client_ver == min_ver:
                if min_build <= 0 or client_build is None or client_build >= min_build:
                    return False
            # client_ver < min_ver -> rejected below
        else:
            if min_build <= 0 or client_build is None or client_build >= min_build:
                return False

        payload = {
            "error": "version_unsupported",
            "min_build": min_build,
            "min_version": policy["min_version"],
            "update_url": policy["update_url"],
            "message": policy["update_message"],
        }
        # Legacy Beta builds (< 44) force-logout immediately when /api/v1/user/me returns 401.
        is_legacy_beta = (client_ver is None and client_build is not None and client_build < 44)
        status = 401 if (path == "/api/v1/user/me" and is_legacy_beta) else 426
        self.send_json(status, payload)
        return True

    def is_admin_authenticated(self) -> bool:
        token = (self.headers.get("X-Admin-Token") or "").strip()
        if not token:
            token = self.bearer_token() or ""
        if not token:
            return False
        now_ts = time.time()
        exp = _ADMIN_TOKENS.get(token)
        if exp is None or exp < now_ts:
            _ADMIN_TOKENS.pop(token, None)
            return False
        return True

    def do_OPTIONS(self) -> None:
        self.send_json(200, {"ok": True})

    def redirect_legacy_admin(self, path: str) -> bool:
        if self.client_address[0] in ("127.0.0.1", "::1") or isinstance(self.connection, ssl.SSLSocket):
            return False
        if path == "/admin" or path.startswith("/admin/"):
            self.send_response(302)
            self.send_header("Location", "https://albertmc.top/vouser-admin/")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return True
        if path.startswith("/api/v1/admin/"):
            self.close_connection = True
            self.send_json(403, {"error": "https_required", "message": "请使用 https://albertmc.top/vouser-admin/"})
            return True
        return False

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        if self.redirect_legacy_admin(path):
            return
        if path == "/health" or path == "":
            policy = get_runtime_version_policy()
            self.send_json(200, {
                "ok": True,
                "service": "vouser-api",
                "min_build": policy["min_build"],
                "min_version": policy["min_version"],
                "time": utc_now_iso(),
            })
            return

        if parsed.path == "/admin":
            self.send_response(308)
            self.send_header("Location", "admin/")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return

        if path == "/admin" or path.startswith("/admin/"):
            self.handle_admin_static(path)
            return

        if path == "/api/v1/admin/settings/ai":
            self.handle_ai(admin=True)
            return

        if path == "/api/v1/admin/overview":
            self.handle_admin_overview(parsed)
            return

        if path == "/api/v1/auth/config":
            policy = get_runtime_version_policy()
            self.send_json(200, {
                "ok": True,
                "apple_strict_verify": APPLE_STRICT_VERIFY,
                "min_build": policy["min_build"],
                "min_version": policy["min_version"],
                "update_message": policy["update_message"],
                "update_url": policy["update_url"],
            })
            return

        if self.reject_if_outdated_client(path):
            return

        if path == "/api/v1/ai/status":
            self.handle_ai()
            return

        if path.startswith("/api/v1/companions/"):
            self.handle_companions_get(path, parsed)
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
            self.handle_map_proxy(parsed)
            return

        self.send_json(404, {"error": "not_found"})

    def do_POST(self) -> None:
        path = urlparse(self.path).path.rstrip("/")
        if self.redirect_legacy_admin(path):
            return
        if path.startswith("/api/v1/admin/"):
            body = self.read_json()
            self.handle_admin_post(path, body)
            return
        if self.reject_if_outdated_client(path):
            return
        if path == "/api/v1/ai/chat":
            self.handle_ai(body=self.read_json(1048576))
            return
        if path == "/api/v1/companions/file/upload":
            self.handle_companions_post(path, self.read_json(30 * 1024 * 1024))
            return
        if path in ("/api/v1/companions/trip/share", "/api/v1/companions/trip/push"):
            self.handle_companions_post(path, self.read_json(16 * 1024 * 1024))
            return
        if path.startswith("/api/v1/companions/"):
            self.handle_companions_post(path, self.read_json(512 * 1024))
            return
        body = self.read_json()

        if path == "/api/v1/auth/login":
            self.handle_auth_login(body)
            return
        if path == "/api/v1/auth/email/send-code":
            self.handle_send_email_code(body)
            return
        if path == "/api/v1/auth/email/verify-code":
            self.handle_verify_email_code(body)
            return
        if path == "/api/v1/auth/password/reset":
            self.handle_reset_password(body)
            return
        if path == "/api/v1/user/password":
            self.handle_change_password(body)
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
        verification_code = str(body.get("code", "")).strip()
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
            client_bundle_id = str(body.get("bundle_id", "")).strip() or None
            if identity_token:
                claims, err = verify_apple_identity_token(
                    identity_token,
                    expected_sub=provider_user_id or None,
                    client_bundle_id=client_bundle_id,
                )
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
            email_ok, email_err = validate_email(account)
            if not email_ok:
                self.send_json(400, {"error": "invalid_email", "message": email_err})
                return
            if not password:
                self.send_json(400, {"error": "missing_password", "message": "请输入密码。"})
                return
            if provider == "register":
                pw_ok, pw_err = validate_password(password)
                if not pw_ok:
                    self.send_json(400, {"error": "weak_password", "message": pw_err})
                    return
            account = account.lower()
            provider_key = f"account:{account}"

        now = utc_now_iso()
        with _DB_LOCK:
            conn = get_conn()
            try:
                user = conn.execute("SELECT * FROM users WHERE provider_key = ?", (provider_key,)).fetchone()
                is_new_user = False

                if provider == "register":
                    if user is not None:
                        self.send_json(409, {"error": "account_exists", "message": "该邮箱已注册，请直接登录。"})
                        return
                    if not verification_code or len(verification_code) != 6 or not verification_code.isdigit():
                        self.send_json(400, {"error": "invalid_code", "message": "请输入 6 位邮箱验证码。"})
                        return
                    now_ts = int(time.time())
                    code_rec = conn.execute(
                        "SELECT code_hash, expires_at FROM email_codes WHERE email = ? AND purpose = 'register'",
                        (account,),
                    ).fetchone()
                    if code_rec is None or now_ts > int(code_rec["expires_at"]) or not verify_password(verification_code, code_rec["code_hash"]):
                        self.send_json(400, {"error": "invalid_code", "message": "邮箱验证码无效或已过期，请重新获取。"})
                        return
                    uid = generate_unique_uid(conn)
                    username = generate_unique_default_username(conn)
                    pw_hash = hash_password(password)
                    conn.execute(
                        """
                        INSERT INTO users (uid, provider, provider_key, account_identifier, password_hash, username, bio, created_at, updated_at)
                        VALUES (?, 'account', ?, ?, ?, ?, '', ?, ?)
                        """,
                        (uid, provider_key, account, pw_hash, username, now, now),
                    )
                    conn.execute("DELETE FROM email_codes WHERE email = ? AND purpose = 'register'", (account,))
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    is_new_user = True
                elif provider == "account":
                    if user is None:
                        self.send_json(404, {"error": "account_not_found", "message": "该邮箱尚未注册，请先注册新账号。"})
                        return
                    if not verify_password(password, user["password_hash"]):
                        self.send_json(401, {"error": "invalid_credentials", "message": "邮箱或密码不正确。"})
                        return
                elif user is None:
                    # First-time Apple ID login creates user with unique UID + 旅行者xxxxx
                    uid = generate_unique_uid(conn)
                    username = generate_unique_default_username(conn)
                    conn.execute(
                        """
                        INSERT INTO users (uid, provider, provider_key, account_identifier, password_hash, username, bio, created_at, updated_at)
                        VALUES (?, 'apple', ?, ?, NULL, ?, '', ?, ?)
                        """,
                        (uid, provider_key, account or provider_user_id, username, now, now),
                    )
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    is_new_user = True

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

    def handle_change_password(self, body: dict[str, Any]) -> None:
        current_pw = str(body.get("current_password", "")).strip()
        new_pw = str(body.get("new_password", "")).strip()
        pw_ok, pw_err = validate_password(new_pw)
        if not pw_ok:
            self.send_json(400, {"error": "weak_password", "message": pw_err})
            return

        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                if user["provider"] != "account":
                    self.send_json(400, {"error": "unsupported_provider", "message": "Apple ID 登录账号无需在此修改密码。"})
                    return
                if not current_pw or not verify_password(current_pw, user["password_hash"]):
                    self.send_json(401, {"error": "invalid_credentials", "message": "当前密码不正确。"})
                    return
                conn.execute(
                    "UPDATE users SET password_hash = ?, updated_at = ? WHERE uid = ?",
                    (hash_password(new_pw), utc_now_iso(), user["uid"]),
                )
                conn.execute("DELETE FROM sessions WHERE uid = ?", (user["uid"],))
                conn.commit()
                self.send_json(200, {
                    "ok": True,
                    "signed_out_all": True,
                    "message": "密码已修改，所有设备已安全登出，请使用新密码重新登录。",
                })
            finally:
                conn.close()

    def handle_send_email_code(self, body: dict[str, Any]) -> None:
        email = str(body.get("email", "")).strip().lower()
        purpose = str(body.get("purpose", "reset")).strip().lower()
        if purpose not in {"reset", "verify", "register"}:
            purpose = "reset"
        ok, err = validate_email(email)
        if not ok:
            self.send_json(400, {"error": "invalid_email", "message": err})
            return
        now_ts = int(time.time())
        with _DB_LOCK:
            conn = get_conn()
            try:
                if purpose == "reset":
                    user = conn.execute("SELECT uid FROM users WHERE provider_key = ?", (f"account:{email}",)).fetchone()
                    if user is None:
                        self.send_json(404, {"error": "account_not_found", "message": "该邮箱尚未注册。"})
                        return
                elif purpose == "register":
                    user = conn.execute("SELECT uid FROM users WHERE provider_key = ?", (f"account:{email}",)).fetchone()
                    if user is not None:
                        self.send_json(409, {"error": "account_exists", "message": "该邮箱已注册，请直接登录。"})
                        return
                existing = conn.execute(
                    "SELECT created_at FROM email_codes WHERE email = ? AND purpose = ?",
                    (email, purpose),
                ).fetchone()
                if existing is not None and (now_ts - int(existing["created_at"])) < 60:
                    self.send_json(429, {"error": "rate_limited", "message": "发送过于频繁，请 60 秒后再试。"})
                    return
                code = f"{secrets.randbelow(900_000) + 100_000:06d}"
                sent, send_err = send_smtp_code(email, code, purpose)
                if not sent:
                    self.send_json(503, {"error": "smtp_not_configured", "message": send_err})
                    return
                conn.execute(
                    """
                    INSERT OR REPLACE INTO email_codes (email, purpose, code_hash, expires_at, created_at)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    (email, purpose, hash_password(code), now_ts + 600, now_ts),
                )
                conn.commit()
                self.send_json(200, {"ok": True, "message": "验证码已发送至您的邮箱，10 分钟内有效。"})
            finally:
                conn.close()

    def handle_verify_email_code(self, body: dict[str, Any]) -> None:
        email = str(body.get("email", "")).strip().lower()
        code = str(body.get("code", "")).strip()
        purpose = str(body.get("purpose", "reset")).strip().lower()
        if purpose not in {"reset", "verify", "register"}:
            purpose = "reset"
        ok, err = validate_email(email)
        if not ok:
            self.send_json(400, {"error": "invalid_email", "message": err})
            return
        if not code or len(code) != 6 or not code.isdigit():
            self.send_json(400, {"error": "invalid_code", "message": "请输入 6 位邮箱验证码。"})
            return
        now_ts = int(time.time())
        with _DB_LOCK:
            conn = get_conn()
            try:
                rec = conn.execute(
                    "SELECT code_hash, expires_at FROM email_codes WHERE email = ? AND purpose = ?",
                    (email, purpose),
                ).fetchone()
                if rec is None or now_ts > int(rec["expires_at"]) or not verify_password(code, rec["code_hash"]):
                    self.send_json(400, {"error": "invalid_code", "message": "验证码错误或已过期，请重新输入。"})
                    return
                self.send_json(200, {"ok": True, "message": "验证码验证通过。"})
            finally:
                conn.close()

    def handle_reset_password(self, body: dict[str, Any]) -> None:
        email = str(body.get("email", "")).strip().lower()
        code = str(body.get("code", "")).strip()
        new_pw = str(body.get("new_password", "")).strip()
        ok, err = validate_email(email)
        if not ok:
            self.send_json(400, {"error": "invalid_email", "message": err})
            return
        if not code or len(code) != 6 or not code.isdigit():
            self.send_json(400, {"error": "invalid_code", "message": "请输入 6 位邮箱验证码。"})
            return
        pw_ok, pw_err = validate_password(new_pw)
        if not pw_ok:
            self.send_json(400, {"error": "weak_password", "message": pw_err})
            return

        now_ts = int(time.time())
        with _DB_LOCK:
            conn = get_conn()
            try:
                rec = conn.execute(
                    "SELECT code_hash, expires_at FROM email_codes WHERE email = ? AND purpose = 'reset'",
                    (email,),
                ).fetchone()
                if rec is None or now_ts > int(rec["expires_at"]) or not verify_password(code, rec["code_hash"]):
                    self.send_json(400, {"error": "invalid_code", "message": "验证码无效或已过期，请重新获取。"})
                    return
                target_user = conn.execute(
                    "SELECT uid FROM users WHERE provider_key = ?",
                    (f"account:{email}",),
                ).fetchone()
                if target_user is None:
                    self.send_json(404, {"error": "account_not_found", "message": "该邮箱尚未注册。"})
                    return
                conn.execute(
                    "UPDATE users SET password_hash = ?, updated_at = ? WHERE uid = ?",
                    (hash_password(new_pw), utc_now_iso(), target_user["uid"]),
                )
                conn.execute("DELETE FROM sessions WHERE uid = ?", (target_user["uid"],))
                conn.execute("DELETE FROM email_codes WHERE email = ? AND purpose = 'reset'", (email,))
                conn.commit()
                self.send_json(200, {"ok": True, "signed_out_all": True, "message": "密码已重置，所有设备已登出，请使用新密码登录。"})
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
        raw_plan = str(body.get("plan", "")).strip().lower()
        plan_days_map = {
            "trial": 3,
            "monthly": 30,
            "yearly": 365,
            "lifetime": 0,
        }
        if raw_plan in plan_days_map:
            plan = raw_plan
            days = plan_days_map[plan]
        else:
            days = int(body.get("days", 3) or 3)
            days = max(1, min(days, 3650))
            if days <= 7:
                plan = "trial"
            elif days <= 60:
                plan = "monthly"
            else:
                plan = "yearly"

        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return

                active_now, current_plan = is_user_member_active(user)
                if active_now and current_plan == "lifetime":
                    self.send_json(200, {"ok": True, "user": serialize_user(conn, user, session["device_id"])})
                    return

                if plan == "trial" and bool(user["trial_used"]):
                    self.send_json(409, {"error": "trial_already_used", "message": "每个账号仅可免费试用一次，请选择会员计划。"})
                    return

                now_iso = utc_now_iso()
                if plan == "lifetime":
                    conn.execute(
                        """
                        UPDATE users
                        SET is_member = 1, trial_used = 1, membership_plan = 'lifetime',
                            membership_expires_at = NULL, updated_at = ?
                        WHERE uid = ?
                        """,
                        (now_iso, user["uid"]),
                    )
                else:
                    base_time = datetime.now(timezone.utc)
                    existing_exp = user["membership_expires_at"]
                    if active_now and existing_exp:
                        try:
                            parsed_exp = datetime.strptime(existing_exp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
                            if parsed_exp > base_time:
                                base_time = parsed_exp
                        except Exception:
                            pass
                    expires = (base_time + timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
                    new_trial_used = 1 if (plan == "trial" or bool(user["trial_used"])) else 0
                    conn.execute(
                        """
                        UPDATE users
                        SET is_member = 1, trial_used = ?, membership_plan = ?,
                            membership_expires_at = ?, updated_at = ?
                        WHERE uid = ?
                        """,
                        (new_trial_used, plan, expires, now_iso, user["uid"]),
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
                active_member, _ = is_user_member_active(user)
                if not active_member:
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

    # MARK: - Admin Web Console & Management API

    def handle_admin_static(self, path: str) -> None:
        rel = path[len("/admin"):].lstrip("/")
        if not rel:
            rel = "index.html"
        admin_root = os.path.realpath(ADMIN_DIR)
        target = os.path.realpath(os.path.join(admin_root, rel))
        if not (target == admin_root or target.startswith(admin_root + os.sep)):
            self.send_json(403, {"error": "forbidden"})
            return
        if not os.path.isfile(target):
            target = os.path.join(admin_root, "index.html")
            if not os.path.isfile(target):
                self.send_json(404, {"error": "admin_ui_missing", "message": "管理后台前端文件未部署。"})
                return
        ext = os.path.splitext(target)[1].lower()
        ctype_map = {
            ".html": "text/html; charset=utf-8",
            ".js": "application/javascript; charset=utf-8",
            ".mjs": "application/javascript; charset=utf-8",
            ".css": "text/css; charset=utf-8",
            ".svg": "image/svg+xml",
            ".png": "image/png",
            ".ico": "image/x-icon",
            ".json": "application/json; charset=utf-8",
            ".woff2": "font/woff2",
        }
        ctype = ctype_map.get(ext, "application/octet-stream")
        with open(target, "rb") as f:
            raw = f.read()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store" if ext == ".html" else "public, max-age=31536000, immutable")
        self.end_headers()
        self.wfile.write(raw)

    def handle_companions_get(self, path: str, parsed) -> None:
        qs = parse_qs(parsed.query)
        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                uid = user["uid"]
                if path == "/api/v1/companions/state":
                    data = vouser_companions.get_state(conn, uid)
                    conn.commit()
                    self.send_json(200, data)
                elif path == "/api/v1/companions/lookup":
                    target = (qs.get("uid") or [""])[0]
                    data = vouser_companions.lookup_user(conn, uid, target)
                    conn.commit()
                    self.send_json(200, data)
                elif path == "/api/v1/companions/sync":
                    raw_files = (qs.get("file_ids") or [""])[0]
                    tracked = [x for x in raw_files.split(",") if x.strip()]
                    data = vouser_companions.sync(conn, uid, tracked)
                    conn.commit()
                    self.send_json(200, data)
                elif path == "/api/v1/companions/trip/sync":
                    data = vouser_companions.sync_trips(conn, uid)
                    data["ok"] = True
                    conn.commit()
                    self.send_json(200, data)
                elif path == "/api/v1/companions/file/download":
                    file_id = (qs.get("file_id") or [""])[0]
                    raw, filename, mime = vouser_companions.download_file(conn, uid, file_id)
                    conn.commit()
                    self.send_response(200)
                    self.send_header("Content-Type", mime or "application/octet-stream")
                    self.send_header("Content-Length", str(len(raw)))
                    self.send_header("X-Vouser-Filename", quote(filename))
                    self.end_headers()
                    self.wfile.write(raw)
                else:
                    self.send_json(404, {"error": "not_found"})
            except vouser_companions.CompanionProblem as exc:
                conn.rollback()
                self.send_json(exc.status, {"error": exc.code, "message": exc.message})
            except Exception as exc:
                conn.rollback()
                self.send_json(500, {"error": "companions_error", "message": f"旅行伙伴服务异常：{type(exc).__name__}"})
            finally:
                conn.close()

    def handle_companions_post(self, path: str, body: dict) -> None:
        with _DB_LOCK:
            conn = get_conn()
            try:
                user, session = self.authenticate(conn)
                if user is None or session is None:
                    self.send_json(401, {"error": "session_revoked", "message": "登录状态已失效，请重新登录。"})
                    return
                uid = user["uid"]
                if path == "/api/v1/companions/request":
                    data = vouser_companions.send_request(conn, uid, body)
                elif path == "/api/v1/companions/respond":
                    data = vouser_companions.respond_request(conn, uid, body)
                elif path == "/api/v1/companions/remove":
                    data = vouser_companions.remove_friend(conn, uid, body)
                elif path == "/api/v1/companions/send":
                    data = vouser_companions.send_message(conn, uid, body)
                elif path == "/api/v1/companions/read":
                    data = vouser_companions.mark_read(conn, uid, body)
                elif path == "/api/v1/companions/file/upload":
                    data = vouser_companions.upload_file(conn, uid, body)
                elif path == "/api/v1/companions/file/saved":
                    data = vouser_companions.mark_file_saved(conn, uid, body)
                elif path == "/api/v1/companions/trip/share":
                    data = vouser_companions.share_trip(conn, uid, body)
                elif path == "/api/v1/companions/trip/apply":
                    data = vouser_companions.apply_trip_collab(conn, uid, body)
                elif path == "/api/v1/companions/trip/manage":
                    data = vouser_companions.manage_trip_collab(conn, uid, body)
                elif path == "/api/v1/companions/trip/push":
                    data = vouser_companions.push_trip_update(conn, uid, body)
                elif path == "/api/v1/companions/trip/revoke":
                    data = vouser_companions.revoke_trip(conn, uid, body)
                else:
                    self.send_json(404, {"error": "not_found"})
                    return
                conn.commit()
                self.send_json(200, data)
            except vouser_companions.CompanionProblem as exc:
                conn.rollback()
                self.send_json(exc.status, {"error": exc.code, "message": exc.message})
            except Exception as exc:
                conn.rollback()
                self.send_json(500, {"error": "companions_error", "message": f"旅行伙伴服务异常：{type(exc).__name__}"})
            finally:
                conn.close()

    def handle_ai(self, admin=False, body=None):
        if admin and not self.is_admin_authenticated():
            self.send_json(401, {"error": "admin_unauthorized", "message": "请先登录管理后台。"})
            return
        if self.client_address[0] not in ("127.0.0.1", "::1") and not isinstance(self.connection, ssl.SSLSocket):
            self.send_json(403, {"error": "https_required", "message": "请通过本机 HTTPS 反向代理访问 AI 服务。"})
            return
        try:
            if admin:
                result = vouser_ai.admin_config(DB_PATH, body)
            else:
                result = vouser_ai.member_request(self, DB_PATH, get_conn, is_user_member_active, body)
        except vouser_ai.Problem as problem:
            self.send_json(problem.status, problem.payload)
            return
        except (ValueError, OSError, sqlite3.Error, KeyError, TypeError):
            self.send_json(500, {"error": "ai_config", "message": "请检查 AI 配置及服务端存储。"})
            return
        self.send_json(200, result)

    def handle_admin_overview(self, parsed: Any) -> None:
        if not self.is_admin_authenticated():
            self.send_json(401, {"error": "admin_unauthorized", "message": "请先登录管理后台。"})
            return
        qs = dict(parse_qsl(parsed.query, keep_blank_values=True))
        query = qs.get("q", "").strip().lower()
        filter_mode = qs.get("filter", "all").strip().lower()

        with _DB_LOCK:
            conn = get_conn()
            try:
                user_rows = conn.execute("SELECT * FROM users ORDER BY created_at DESC").fetchall()
                session_rows = conn.execute(
                    "SELECT uid, device_id, device_name, device_model, os_version, created_at, last_active_at FROM sessions ORDER BY last_active_at DESC"
                ).fetchall()
            finally:
                conn.close()

        devices_by_uid: dict[str, list[dict[str, Any]]] = {}
        for r in session_rows:
            devices_by_uid.setdefault(r["uid"], []).append({
                "device_id": r["device_id"],
                "device_name": r["device_name"],
                "device_model": r["device_model"],
                "os_version": r["os_version"],
                "created_at": r["created_at"],
                "last_active_at": r["last_active_at"],
            })

        total_users = len(user_rows)
        active_members = 0
        lifetime_members = 0
        filtered_users: list[dict[str, Any]] = []

        for u in user_rows:
            active, plan = is_user_member_active(u)
            is_life = active and plan == "lifetime"
            if active:
                active_members += 1
            if is_life:
                lifetime_members += 1
            if filter_mode == "members" and not active:
                continue
            if filter_mode == "free" and active:
                continue
            if query:
                hay = f"{u['uid']} {u['username']} {u['account_identifier'] or ''} {u['provider']}".lower()
                if query not in hay:
                    continue
            filtered_users.append({
                "uid": u["uid"],
                "provider": u["provider"],
                "account_identifier": u["account_identifier"] or "",
                "username": u["username"],
                "bio": u["bio"] or "",
                "is_member": active,
                "membership_plan": plan,
                "is_lifetime": is_life,
                "membership_expires_at": None if is_life else (u["membership_expires_at"] if active else None),
                "trial_used": bool(u["trial_used"]),
                "last_username_change_month": u["last_username_change_month"],
                "created_at": u["created_at"],
                "updated_at": u["updated_at"],
                "devices": devices_by_uid.get(u["uid"], []),
            })

        self.send_json(200, {
            "ok": True,
            "stats": {
                "total_users": total_users,
                "active_members": active_members,
                "lifetime_members": lifetime_members,
                "online_sessions": len(session_rows),
            },
            "version_policy": get_runtime_version_policy(),
            "users": filtered_users,
        })

    def handle_admin_post(self, path: str, body: dict[str, Any]) -> None:
        if path == "/api/v1/admin/login":
            expected = os.environ.get("VOUSER_ADMIN_PASSWORD", "").strip()
            if not expected:
                self.send_json(503, {"error": "admin_not_configured", "message": "服务端尚未设置 VOUSER_ADMIN_PASSWORD，请在 vouser_secrets.env 中配置后重启。"})
                return
            supplied = str(body.get("password", "")).strip()
            if not supplied or not secrets.compare_digest(supplied, expected):
                self.send_json(401, {"error": "invalid_admin_password", "message": "管理员密码错误。"})
                return
            # Prune expired admin tokens
            now_ts = time.time()
            for tok, exp in list(_ADMIN_TOKENS.items()):
                if exp < now_ts:
                    _ADMIN_TOKENS.pop(tok, None)
            new_tok = secrets.token_urlsafe(32)
            _ADMIN_TOKENS[new_tok] = now_ts + ADMIN_TOKEN_TTL
            self.send_json(200, {"ok": True, "token": new_tok, "expires_in": ADMIN_TOKEN_TTL})
            return

        if path == "/api/v1/admin/logout":
            tok = (self.headers.get("X-Admin-Token") or "").strip() or (self.bearer_token() or "")
            if tok:
                _ADMIN_TOKENS.pop(tok, None)
            self.send_json(200, {"ok": True})
            return

        if not self.is_admin_authenticated():
            self.send_json(401, {"error": "admin_unauthorized", "message": "管理员登录已过期，请重新登录。"})
            return

        if path == "/api/v1/admin/settings/ai":
            self.handle_ai(admin=True, body=body)
            return

        if path == "/api/v1/admin/user/membership":
            uid = str(body.get("uid", "")).strip()
            action = str(body.get("action", "")).strip().lower()
            reset_trial = bool(body.get("reset_trial", False))
            if not uid:
                self.send_json(400, {"error": "missing_uid", "message": "缺少目标 UID。"})
                return
            now_iso = utc_now_iso()
            with _DB_LOCK:
                conn = get_conn()
                try:
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    if user is None:
                        self.send_json(404, {"error": "user_not_found", "message": "未找到该 UID 用户。"})
                        return
                    if action == "free":
                        conn.execute(
                            """
                            UPDATE users
                            SET is_member = 0, membership_plan = 'free', membership_expires_at = NULL,
                                trial_used = ?, updated_at = ?
                            WHERE uid = ?
                            """,
                            (0 if reset_trial else int(user["trial_used"]), now_iso, uid),
                        )
                    elif action == "lifetime":
                        conn.execute(
                            """
                            UPDATE users
                            SET is_member = 1, trial_used = 1, membership_plan = 'lifetime',
                                membership_expires_at = NULL, updated_at = ?
                            WHERE uid = ?
                            """,
                            (now_iso, uid),
                        )
                    else:
                        days_map = {"trial": 3, "monthly": 30, "yearly": 365}
                        if action in days_map:
                            plan = action
                            days = days_map[action]
                        elif action == "custom_days":
                            days = max(1, min(int(body.get("days", 30) or 30), 3650))
                            plan = "yearly" if days >= 365 else ("monthly" if days >= 28 else "trial")
                        else:
                            self.send_json(400, {"error": "invalid_action", "message": "无效的会员操作。"})
                            return
                        stack = bool(body.get("stack", True))
                        base_time = datetime.now(timezone.utc)
                        active_now, cur_plan = is_user_member_active(user)
                        if stack and active_now and cur_plan != "lifetime" and user["membership_expires_at"]:
                            try:
                                parsed_exp = datetime.strptime(user["membership_expires_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
                                if parsed_exp > base_time:
                                    base_time = parsed_exp
                            except Exception:
                                pass
                        expires = (base_time + timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
                        trial_flag = 0 if reset_trial else (1 if (plan == "trial" or bool(user["trial_used"])) else 0)
                        conn.execute(
                            """
                            UPDATE users
                            SET is_member = 1, trial_used = ?, membership_plan = ?,
                                membership_expires_at = ?, updated_at = ?
                            WHERE uid = ?
                            """,
                            (trial_flag, plan, expires, now_iso, uid),
                        )
                    conn.commit()
                    updated = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    self.send_json(200, {"ok": True, "user": serialize_user(conn, updated)})
                finally:
                    conn.close()
            return

        if path == "/api/v1/admin/user/kick":
            uid = str(body.get("uid", "")).strip()
            device_id = str(body.get("device_id", "")).strip()
            kick_all = bool(body.get("kick_all", False))
            if not uid:
                self.send_json(400, {"error": "missing_uid", "message": "缺少目标 UID。"})
                return
            with _DB_LOCK:
                conn = get_conn()
                try:
                    if kick_all:
                        removed = conn.execute("DELETE FROM sessions WHERE uid = ?", (uid,)).rowcount
                    elif device_id:
                        removed = conn.execute("DELETE FROM sessions WHERE uid = ? AND device_id = ?", (uid, device_id)).rowcount
                    else:
                        self.send_json(400, {"error": "missing_device_id", "message": "请指定设备或选择踢出全部。"})
                        return
                    conn.commit()
                    self.send_json(200, {"ok": True, "removed": removed})
                finally:
                    conn.close()
            return

        if path == "/api/v1/admin/user/profile":
            uid = str(body.get("uid", "")).strip()
            if not uid:
                self.send_json(400, {"error": "missing_uid", "message": "缺少目标 UID。"})
                return
            with _DB_LOCK:
                conn = get_conn()
                try:
                    user = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    if user is None:
                        self.send_json(404, {"error": "user_not_found", "message": "未找到该用户。"})
                        return
                    new_name = str(body.get("username", user["username"])).strip()
                    new_bio = str(body.get("bio", user["bio"])).strip()[:160]
                    reset_month = bool(body.get("reset_username_month", False))
                    if new_name != user["username"]:
                        ok, err = validate_username(new_name)
                        if not ok:
                            self.send_json(400, {"error": "invalid_username", "message": err})
                            return
                        clash = conn.execute(
                            "SELECT uid FROM users WHERE username = ? COLLATE NOCASE AND uid != ?",
                            (new_name, uid),
                        ).fetchone()
                        if clash is not None:
                            self.send_json(409, {"error": "username_taken", "message": "该用户名已被占用。"})
                            return
                    last_month = None if reset_month else user["last_username_change_month"]
                    conn.execute(
                        "UPDATE users SET username = ?, bio = ?, last_username_change_month = ?, updated_at = ? WHERE uid = ?",
                        (new_name, new_bio, last_month, utc_now_iso(), uid),
                    )
                    conn.commit()
                    updated = conn.execute("SELECT * FROM users WHERE uid = ?", (uid,)).fetchone()
                    self.send_json(200, {"ok": True, "user": serialize_user(conn, updated)})
                finally:
                    conn.close()
            return

        if path == "/api/v1/admin/user/delete":
            uid = str(body.get("uid", "")).strip()
            if not uid:
                self.send_json(400, {"error": "missing_uid", "message": "缺少目标 UID。"})
                return
            with _DB_LOCK:
                conn = get_conn()
                try:
                    conn.execute("DELETE FROM sessions WHERE uid = ?", (uid,))
                    deleted = conn.execute("DELETE FROM users WHERE uid = ?", (uid,)).rowcount
                    conn.commit()
                    self.send_json(200, {"ok": True, "deleted": deleted})
                finally:
                    conn.close()
            return

        if path == "/api/v1/admin/settings/version":
            min_build = int(body.get("min_build", 0) or 0)
            min_version = str(body.get("min_version", "1.0.0")).strip() or "1.0.0"
            update_message = str(body.get("update_message", "")).strip()
            update_url = str(body.get("update_url", "")).strip()
            policy = save_runtime_version_policy(min_build, min_version, update_message, update_url)
            self.send_json(200, {"ok": True, "version_policy": policy})
            return

        self.send_json(404, {"error": "not_found"})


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

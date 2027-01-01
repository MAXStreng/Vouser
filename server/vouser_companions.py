import base64
import os
import re
import secrets
import time
import uuid

MAX_FILE_BYTES = 20 * 1024 * 1024
UNSAVED_TTL_SECONDS = 24 * 3600
SAVED_TTL_SECONDS = 30 * 60
ONLINE_WINDOW_SECONDS = 90

ALLOWED_EXTENSIONS = {
    ".pdf",
    ".jpg", ".jpeg", ".png", ".heic", ".heif", ".webp", ".gif",
    ".txt", ".md", ".markdown", ".rtf", ".json", ".csv", ".tsv",
    ".html", ".htm", ".xml", ".yaml", ".yml", ".log",
}

ALLOWED_MIME_PREFIXES = (
    "image/",
    "text/",
)

ALLOWED_MIMES = {
    "application/pdf",
    "application/json",
    "application/rtf",
    "application/xml",
}

FILES_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "companion_files")

SCHEMA = """
CREATE TABLE IF NOT EXISTS companion_presence (
    uid TEXT PRIMARY KEY,
    last_seen INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS companion_requests (
    id TEXT PRIMARY KEY,
    from_uid TEXT NOT NULL,
    to_uid TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_companion_req_to ON companion_requests(to_uid, status);
CREATE INDEX IF NOT EXISTS idx_companion_req_from ON companion_requests(from_uid, status);

CREATE TABLE IF NOT EXISTS companion_friends (
    uid TEXT NOT NULL,
    friend_uid TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (uid, friend_uid)
);

CREATE TABLE IF NOT EXISTS companion_messages (
    id TEXT PRIMARY KEY,
    from_uid TEXT NOT NULL,
    to_uid TEXT NOT NULL,
    kind TEXT NOT NULL,
    text TEXT NOT NULL DEFAULT '',
    file_id TEXT,
    file_name TEXT,
    file_mime TEXT,
    file_size INTEGER,
    created_at INTEGER NOT NULL,
    delivered_at INTEGER,
    read_at INTEGER
);
CREATE INDEX IF NOT EXISTS idx_companion_msg_to ON companion_messages(to_uid, created_at);
CREATE INDEX IF NOT EXISTS idx_companion_msg_pair ON companion_messages(from_uid, to_uid, created_at);

CREATE TABLE IF NOT EXISTS companion_receipts (
    id TEXT PRIMARY KEY,
    from_uid TEXT NOT NULL,
    to_uid TEXT NOT NULL,
    message_id TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_companion_rcpt_to ON companion_receipts(to_uid, created_at);

CREATE TABLE IF NOT EXISTS companion_files (
    id TEXT PRIMARY KEY,
    owner_uid TEXT NOT NULL,
    peer_uid TEXT,
    filename TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    size_bytes INTEGER NOT NULL,
    disk_path TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    saved_at INTEGER,
    expires_at INTEGER NOT NULL,
    deleted_at INTEGER
);
CREATE INDEX IF NOT EXISTS idx_companion_files_exp ON companion_files(expires_at, deleted_at);

CREATE TABLE IF NOT EXISTS trip_shares (
    share_id TEXT PRIMARY KEY,
    trip_id TEXT NOT NULL,
    owner_uid TEXT NOT NULL,
    owner_username TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',
    destination TEXT NOT NULL DEFAULT '',
    date_range TEXT NOT NULL DEFAULT '',
    trip_json TEXT,
    ledger_json TEXT,
    version INTEGER NOT NULL DEFAULT 1,
    active INTEGER NOT NULL DEFAULT 1,
    status_reason TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_trip_shares_owner ON trip_shares(owner_uid, active);
CREATE INDEX IF NOT EXISTS idx_trip_shares_trip ON trip_shares(trip_id, owner_uid);

CREATE TABLE IF NOT EXISTS trip_collaborators (
    share_id TEXT NOT NULL,
    uid TEXT NOT NULL,
    username TEXT NOT NULL DEFAULT '',
    role TEXT NOT NULL DEFAULT 'pending',
    revoked_notified INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (share_id, uid)
);
CREATE INDEX IF NOT EXISTS idx_trip_collab_uid ON trip_collaborators(uid, role);
"""


class CompanionProblem(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message


def _now() -> int:
    return int(time.time())


def _safe_filename(name: str) -> str:
    base = os.path.basename((name or "file").strip())
    base = re.sub(r'[\\/:*?"<>|\x00-\x1f]+', "_", base).strip(" ._")
    if not base:
        base = "file"
    return base[:120]


def _is_allowed_file(filename: str, mime_type: str) -> bool:
    ext = os.path.splitext(filename.lower())[1]
    mime = (mime_type or "").lower().split(";")[0].strip()
    if ext in ALLOWED_EXTENSIONS:
        return True
    if mime in ALLOWED_MIMES or any(mime.startswith(p) for p in ALLOWED_MIME_PREFIXES):
        return True
    return False


def touch_presence(conn, uid: str) -> None:
    conn.execute(
        "INSERT INTO companion_presence(uid, last_seen) VALUES (?, ?) "
        "ON CONFLICT(uid) DO UPDATE SET last_seen = excluded.last_seen",
        (uid, _now()),
    )


def cleanup_expired_files(conn) -> int:
    now = _now()
    rows = conn.execute(
        "SELECT id, disk_path FROM companion_files WHERE deleted_at IS NULL AND expires_at <= ?",
        (now,),
    ).fetchall()
    removed = 0
    for row in rows:
        path = row["disk_path"]
        if path and os.path.isfile(path):
            try:
                os.remove(path)
            except OSError:
                pass
        conn.execute("UPDATE companion_files SET deleted_at = ? WHERE id = ?", (now, row["id"]))
        removed += 1
    return removed


def _user_summary(conn, uid: str) -> dict | None:
    row = conn.execute(
        "SELECT u.uid, u.username, u.bio, COALESCE(p.last_seen, 0) AS last_seen "
        "FROM users u LEFT JOIN companion_presence p ON p.uid = u.uid WHERE u.uid = ?",
        (uid,),
    ).fetchone()
    if not row:
        return None
    last_seen = int(row["last_seen"] or 0)
    online = last_seen > 0 and (_now() - last_seen) <= ONLINE_WINDOW_SECONDS
    return {
        "uid": row["uid"],
        "username": row["username"],
        "bio": row["bio"] or "",
        "online": online,
        "last_seen": last_seen,
    }


def _are_friends(conn, a: str, b: str) -> bool:
    row = conn.execute(
        "SELECT 1 FROM companion_friends WHERE uid = ? AND friend_uid = ?",
        (a, b),
    ).fetchone()
    return row is not None


def _file_meta(conn, file_id: str | None) -> dict | None:
    if not file_id:
        return None
    row = conn.execute(
        "SELECT id, filename, mime_type, size_bytes, created_at, saved_at, expires_at, deleted_at "
        "FROM companion_files WHERE id = ?",
        (file_id,),
    ).fetchone()
    if not row:
        return None
    now = _now()
    deleted = row["deleted_at"] is not None or int(row["expires_at"]) <= now
    return {
        "file_id": row["id"],
        "file_name": row["filename"],
        "file_mime": row["mime_type"],
        "file_size": int(row["size_bytes"]),
        "saved_at": int(row["saved_at"]) if row["saved_at"] is not None else None,
        "expires_at": int(row["expires_at"]),
        "deleted": deleted,
    }


def get_state(conn, uid: str) -> dict:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)

    friend_rows = conn.execute(
        "SELECT friend_uid FROM companion_friends WHERE uid = ? ORDER BY created_at DESC",
        (uid,),
    ).fetchall()
    friends = []
    for r in friend_rows:
        info = _user_summary(conn, r["friend_uid"])
        if info:
            friends.append(info)

    inc_rows = conn.execute(
        "SELECT id, from_uid, created_at FROM companion_requests "
        "WHERE to_uid = ? AND status = 'pending' ORDER BY created_at DESC",
        (uid,),
    ).fetchall()
    incoming = []
    for r in inc_rows:
        info = _user_summary(conn, r["from_uid"])
        if info:
            incoming.append({
                "id": r["id"],
                "user": info,
                "created_at": int(r["created_at"]),
            })

    out_rows = conn.execute(
        "SELECT id, to_uid, created_at FROM companion_requests "
        "WHERE from_uid = ? AND status = 'pending' ORDER BY created_at DESC",
        (uid,),
    ).fetchall()
    outgoing = []
    for r in out_rows:
        info = _user_summary(conn, r["to_uid"])
        if info:
            outgoing.append({
                "id": r["id"],
                "user": info,
                "created_at": int(r["created_at"]),
            })

    return {
        "ok": True,
        "server_time": _now(),
        "friends": friends,
        "incoming_requests": incoming,
        "outgoing_requests": outgoing,
    }


def lookup_user(conn, uid: str, target_uid: str) -> dict:
    touch_presence(conn, uid)
    target = (target_uid or "").strip()
    if not target:
        raise CompanionProblem(400, "invalid_uid", "请输入有效的 UID。")
    info = _user_summary(conn, target)
    if not info:
        raise CompanionProblem(404, "user_not_found", "未找到该 UID 对应的用户。")
    if target == uid:
        relation = "self"
    elif _are_friends(conn, uid, target):
        relation = "friend"
    elif conn.execute(
        "SELECT 1 FROM companion_requests WHERE from_uid = ? AND to_uid = ? AND status = 'pending'",
        (uid, target),
    ).fetchone():
        relation = "outgoing_pending"
    elif conn.execute(
        "SELECT 1 FROM companion_requests WHERE from_uid = ? AND to_uid = ? AND status = 'pending'",
        (target, uid),
    ).fetchone():
        relation = "incoming_pending"
    else:
        relation = "none"
    info["relation"] = relation
    return {"ok": True, "user": info}


def send_request(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    target = str(body.get("to_uid") or "").strip()
    if not target or target == uid:
        raise CompanionProblem(400, "invalid_uid", "不能添加自己为好友。")
    if not _user_summary(conn, target):
        raise CompanionProblem(404, "user_not_found", "未找到该 UID 对应的用户。")
    if _are_friends(conn, uid, target):
        raise CompanionProblem(409, "already_friends", "你们已经是旅行伙伴了。")
    existing = conn.execute(
        "SELECT id FROM companion_requests WHERE from_uid = ? AND to_uid = ? AND status = 'pending'",
        (uid, target),
    ).fetchone()
    if existing:
        return {"ok": True, "request_id": existing["id"], "status": "pending"}
    reverse = conn.execute(
        "SELECT id FROM companion_requests WHERE from_uid = ? AND to_uid = ? AND status = 'pending'",
        (target, uid),
    ).fetchone()
    now = _now()
    if reverse:
        conn.execute(
            "UPDATE companion_requests SET status = 'accepted', updated_at = ? WHERE id = ?",
            (now, reverse["id"]),
        )
        conn.execute(
            "INSERT OR IGNORE INTO companion_friends(uid, friend_uid, created_at) VALUES (?, ?, ?)",
            (uid, target, now),
        )
        conn.execute(
            "INSERT OR IGNORE INTO companion_friends(uid, friend_uid, created_at) VALUES (?, ?, ?)",
            (target, uid, now),
        )
        return {"ok": True, "request_id": reverse["id"], "status": "accepted"}
    req_id = uuid.uuid4().hex
    conn.execute(
        "INSERT INTO companion_requests(id, from_uid, to_uid, status, created_at, updated_at) "
        "VALUES (?, ?, ?, 'pending', ?, ?)",
        (req_id, uid, target, now, now),
    )
    return {"ok": True, "request_id": req_id, "status": "pending"}


def respond_request(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    req_id = str(body.get("request_id") or "").strip()
    accept = bool(body.get("accept"))
    row = conn.execute(
        "SELECT * FROM companion_requests WHERE id = ? AND to_uid = ? AND status = 'pending'",
        (req_id, uid),
    ).fetchone()
    if not row:
        raise CompanionProblem(404, "request_not_found", "好友申请不存在或已处理。")
    now = _now()
    new_status = "accepted" if accept else "declined"
    conn.execute(
        "UPDATE companion_requests SET status = ?, updated_at = ? WHERE id = ?",
        (new_status, now, req_id),
    )
    if accept:
        from_uid = row["from_uid"]
        conn.execute(
            "INSERT OR IGNORE INTO companion_friends(uid, friend_uid, created_at) VALUES (?, ?, ?)",
            (uid, from_uid, now),
        )
        conn.execute(
            "INSERT OR IGNORE INTO companion_friends(uid, friend_uid, created_at) VALUES (?, ?, ?)",
            (from_uid, uid, now),
        )
    return {"ok": True, "status": new_status}


def remove_friend(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    friend_uid = str(body.get("friend_uid") or "").strip()
    if not friend_uid:
        raise CompanionProblem(400, "invalid_uid", "缺少好友 UID。")
    conn.execute(
        "DELETE FROM companion_friends WHERE (uid = ? AND friend_uid = ?) OR (uid = ? AND friend_uid = ?)",
        (uid, friend_uid, friend_uid, uid),
    )
    conn.execute(
        "DELETE FROM companion_requests WHERE (from_uid = ? AND to_uid = ?) OR (from_uid = ? AND to_uid = ?)",
        (uid, friend_uid, friend_uid, uid),
    )
    file_rows = conn.execute(
        "SELECT id, disk_path FROM companion_files "
        "WHERE deleted_at IS NULL AND ((owner_uid = ? AND peer_uid = ?) OR (owner_uid = ? AND peer_uid = ?))",
        (uid, friend_uid, friend_uid, uid),
    ).fetchall()
    now = _now()
    for fr in file_rows:
        if fr["disk_path"] and os.path.isfile(fr["disk_path"]):
            try:
                os.remove(fr["disk_path"])
            except OSError:
                pass
        conn.execute("UPDATE companion_files SET deleted_at = ? WHERE id = ?", (now, fr["id"]))
    conn.execute(
        "DELETE FROM companion_messages WHERE (from_uid = ? AND to_uid = ?) OR (from_uid = ? AND to_uid = ?)",
        (uid, friend_uid, friend_uid, uid),
    )
    # Revoke any active trip collaboration between the two users.
    shared_rows = conn.execute(
        "SELECT share_id, owner_uid FROM trip_shares WHERE owner_uid IN (?, ?)",
        (uid, friend_uid),
    ).fetchall()
    for sr in shared_rows:
        target_uid = friend_uid if sr["owner_uid"] == uid else uid
        conn.execute(
            "UPDATE trip_collaborators SET role = 'revoked', revoked_notified = 0, updated_at = ? "
            "WHERE share_id = ? AND uid = ? AND role IN ('pending', 'edit', 'view')",
            (now, sr["share_id"], target_uid),
        )
    return {"ok": True}


def upload_file(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)
    filename = _safe_filename(str(body.get("file_name") or ""))
    mime_type = str(body.get("mime_type") or "application/octet-stream").strip().lower()
    raw_b64 = str(body.get("data_base64") or "")
    peer_uid = str(body.get("to_uid") or "").strip() or None
    if not raw_b64:
        raise CompanionProblem(400, "empty_file", "文件内容为空。")
    if not _is_allowed_file(filename, mime_type):
        raise CompanionProblem(400, "unsupported_type", "仅支持常见的 PDF、图片或文本文件。")
    if peer_uid and not _are_friends(conn, uid, peer_uid):
        raise CompanionProblem(403, "not_friends", "只能向好友发送文件。")
    try:
        data = base64.b64decode(raw_b64, validate=True)
    except Exception:
        raise CompanionProblem(400, "invalid_base64", "文件编码无效。")
    if len(data) == 0:
        raise CompanionProblem(400, "empty_file", "文件内容为空。")
    if len(data) > MAX_FILE_BYTES:
        raise CompanionProblem(413, "file_too_large", "文件不能超过 20 MB。")

    os.makedirs(FILES_DIR, exist_ok=True)
    file_id = secrets.token_hex(16)
    disk_path = os.path.join(FILES_DIR, f"{file_id}.bin")
    with open(disk_path, "wb") as f:
        f.write(data)
    now = _now()
    expires_at = now + UNSAVED_TTL_SECONDS
    conn.execute(
        "INSERT INTO companion_files(id, owner_uid, peer_uid, filename, mime_type, size_bytes, disk_path, created_at, expires_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (file_id, uid, peer_uid, filename, mime_type, len(data), disk_path, now, expires_at),
    )
    return {
        "ok": True,
        "file_id": file_id,
        "file_name": filename,
        "file_mime": mime_type,
        "file_size": len(data),
        "expires_at": expires_at,
    }


def download_file(conn, uid: str, file_id: str) -> tuple[bytes, str, str]:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)
    row = conn.execute("SELECT * FROM companion_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise CompanionProblem(404, "file_not_found", "文件不存在。")
    if row["owner_uid"] != uid and row["peer_uid"] != uid:
        raise CompanionProblem(403, "forbidden", "无权访问该文件。")
    if row["deleted_at"] is not None or int(row["expires_at"]) <= _now():
        raise CompanionProblem(410, "file_expired", "文件已超过留存时间并从服务器删除。")
    path = row["disk_path"]
    if not path or not os.path.isfile(path):
        raise CompanionProblem(410, "file_expired", "文件已从服务器清理。")
    with open(path, "rb") as f:
        return f.read(), row["filename"], row["mime_type"]


def mark_file_saved(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)
    file_id = str(body.get("file_id") or "").strip()
    row = conn.execute("SELECT * FROM companion_files WHERE id = ?", (file_id,)).fetchone()
    if not row:
        raise CompanionProblem(404, "file_not_found", "文件不存在。")
    if row["peer_uid"] != uid and row["owner_uid"] != uid:
        raise CompanionProblem(403, "forbidden", "无权操作该文件。")
    now = _now()
    if row["deleted_at"] is not None or int(row["expires_at"]) <= now:
        return {"ok": True, "file_id": file_id, "deleted": True, "expires_at": int(row["expires_at"])}
    new_expires = min(int(row["expires_at"]), now + SAVED_TTL_SECONDS)
    saved_at = int(row["saved_at"]) if row["saved_at"] is not None else now
    conn.execute(
        "UPDATE companion_files SET saved_at = ?, expires_at = ? WHERE id = ?",
        (saved_at, new_expires, file_id),
    )
    return {
        "ok": True,
        "file_id": file_id,
        "saved_at": saved_at,
        "expires_at": new_expires,
        "deleted": False,
    }


def send_message(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)
    to_uid = str(body.get("to_uid") or "").strip()
    kind = str(body.get("kind") or "text").strip().lower()
    text = str(body.get("text") or "").strip()
    msg_id = str(body.get("id") or "").strip() or uuid.uuid4().hex
    file_id = str(body.get("file_id") or "").strip() or None

    if not _are_friends(conn, uid, to_uid):
        raise CompanionProblem(403, "not_friends", "你们还不是好友，无法发送消息。")
    if kind not in ("text", "image", "file", "trip_card"):
        raise CompanionProblem(400, "invalid_kind", "不支持的消息类型。")
    if kind == "text" and not text:
        raise CompanionProblem(400, "empty_message", "消息不能为空。")
    if len(text) > 10000:
        raise CompanionProblem(400, "message_too_long", "单条消息过长。")

    meta = None
    if kind in ("image", "file"):
        if not file_id:
            raise CompanionProblem(400, "missing_file", "缺少文件编号。")
        row = conn.execute(
            "SELECT * FROM companion_files WHERE id = ? AND owner_uid = ? AND deleted_at IS NULL",
            (file_id, uid),
        ).fetchone()
        if not row:
            raise CompanionProblem(404, "file_not_found", "上传的文件不存在或已过期。")
        conn.execute("UPDATE companion_files SET peer_uid = ? WHERE id = ?", (to_uid, file_id))
        meta = _file_meta(conn, file_id)

    now = _now()
    conn.execute(
        "INSERT OR REPLACE INTO companion_messages(id, from_uid, to_uid, kind, text, file_id, file_name, file_mime, file_size, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (
            msg_id,
            uid,
            to_uid,
            kind,
            text,
            file_id,
            meta["file_name"] if meta else None,
            meta["file_mime"] if meta else None,
            meta["file_size"] if meta else None,
            now,
        ),
    )
    return {
        "ok": True,
        "id": msg_id,
        "created_at": now,
        "file": meta,
    }


def mark_read(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    peer_uid = str(body.get("peer_uid") or "").strip()
    ids = body.get("message_ids") or []
    if not isinstance(ids, list):
        raise CompanionProblem(400, "invalid_ids", "消息 ID 列表无效。")
    now = _now()
    for mid in ids[:200]:
        mid = str(mid).strip()
        if not mid:
            continue
        conn.execute(
            "INSERT OR IGNORE INTO companion_receipts(id, from_uid, to_uid, message_id, created_at) "
            "VALUES (?, ?, ?, ?, ?)",
            (uuid.uuid4().hex, uid, peer_uid, mid, now),
        )
        conn.execute(
            "UPDATE companion_messages SET read_at = ? WHERE id = ? AND to_uid = ?",
            (now, mid, uid),
        )
    return {"ok": True}


def sync(conn, uid: str, tracked_file_ids: list[str] | None = None) -> dict:
    touch_presence(conn, uid)
    cleanup_expired_files(conn)
    now = _now()

    msg_rows = conn.execute(
        "SELECT * FROM companion_messages WHERE to_uid = ? AND delivered_at IS NULL ORDER BY created_at ASC LIMIT 200",
        (uid,),
    ).fetchall()
    messages = []
    for r in msg_rows:
        conn.execute("UPDATE companion_messages SET delivered_at = ? WHERE id = ?", (now, r["id"]))
        meta = _file_meta(conn, r["file_id"]) if r["file_id"] else None
        messages.append({
            "id": r["id"],
            "from_uid": r["from_uid"],
            "to_uid": r["to_uid"],
            "kind": r["kind"],
            "text": r["text"],
            "created_at": int(r["created_at"]),
            "file": meta,
        })

    rcpt_rows = conn.execute(
        "SELECT * FROM companion_receipts WHERE to_uid = ? ORDER BY created_at ASC LIMIT 200",
        (uid,),
    ).fetchall()
    receipts = [
        {"from_uid": r["from_uid"], "message_id": r["message_id"], "read_at": int(r["created_at"])}
        for r in rcpt_rows
    ]
    if rcpt_rows:
        conn.executemany(
            "DELETE FROM companion_receipts WHERE id = ?",
            [(r["id"],) for r in rcpt_rows],
        )

    file_statuses = {}
    for fid in (tracked_file_ids or [])[:100]:
        meta = _file_meta(conn, str(fid).strip())
        if meta:
            file_statuses[meta["file_id"]] = meta

    state = get_state(conn, uid)
    state["messages"] = messages
    state["receipts"] = receipts
    state["file_statuses"] = file_statuses
    state.update(sync_trips(conn, uid))
    return state


# MARK: - Trip Sharing & Collaboration

def _serialize_share(conn, share_row, viewer_uid: str) -> dict:
    collab_rows = conn.execute(
        "SELECT uid, username, role, updated_at FROM trip_collaborators "
        "WHERE share_id = ? AND role IN ('pending', 'edit', 'view') ORDER BY updated_at ASC",
        (share_row["share_id"],),
    ).fetchall()
    collaborators = [
        {"uid": c["uid"], "username": c["username"], "role": c["role"], "updated_at": int(c["updated_at"])}
        for c in collab_rows
    ]
    if share_row["owner_uid"] == viewer_uid:
        viewer_role = "owner"
    else:
        match = next((c for c in collaborators if c["uid"] == viewer_uid), None)
        viewer_role = match["role"] if match else "revoked"
    return {
        "share_id": share_row["share_id"],
        "trip_id": share_row["trip_id"],
        "owner_uid": share_row["owner_uid"],
        "owner_username": share_row["owner_username"],
        "title": share_row["title"],
        "destination": share_row["destination"],
        "date_range": share_row["date_range"],
        "trip_json": share_row["trip_json"],
        "ledger_json": share_row["ledger_json"],
        "version": int(share_row["version"]),
        "active": bool(share_row["active"]),
        "status_reason": share_row["status_reason"],
        "viewer_role": viewer_role,
        "collaborators": collaborators,
        "updated_at": int(share_row["updated_at"]),
    }


def share_trip(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    owner_info = _user_summary(conn, uid)
    owner_name = owner_info["username"] if owner_info else f"UID {uid}"
    trip_id = str(body.get("trip_id") or "").strip()
    title = str(body.get("title") or "").strip()[:120]
    destination = str(body.get("destination") or "").strip()[:120]
    date_range = str(body.get("date_range") or "").strip()[:80]
    trip_json = body.get("trip_json")
    ledger_json = body.get("ledger_json")
    recipients = body.get("recipient_uids") or []
    if not trip_id or not trip_json:
        raise CompanionProblem(400, "invalid_trip", "缺少旅行卡片数据。")
    if not isinstance(trip_json, str):
        raise CompanionProblem(400, "invalid_trip", "旅行卡片格式无效。")

    now = _now()
    existing = conn.execute(
        "SELECT * FROM trip_shares WHERE trip_id = ? AND owner_uid = ?",
        (trip_id, uid),
    ).fetchone()
    if existing:
        share_id = existing["share_id"]
        version = int(existing["version"]) + 1
        conn.execute(
            "UPDATE trip_shares SET owner_username=?, title=?, destination=?, date_range=?, "
            "trip_json=?, ledger_json=?, version=?, active=1, status_reason=NULL, updated_at=? WHERE share_id=?",
            (owner_name, title, destination, date_range, trip_json, ledger_json, version, now, share_id),
        )
    else:
        share_id = uuid.uuid4().hex
        version = 1
        conn.execute(
            "INSERT INTO trip_shares(share_id, trip_id, owner_uid, owner_username, title, destination, date_range, "
            "trip_json, ledger_json, version, active, created_at, updated_at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)",
            (share_id, trip_id, uid, owner_name, title, destination, date_range, trip_json, ledger_json, version, now, now),
        )

    sent_to = []
    import json as _json
    for r_uid in recipients[:30]:
        r_uid = str(r_uid).strip()
        if not r_uid or r_uid == uid or not _are_friends(conn, uid, r_uid):
            continue
        card_payload = _json.dumps({
            "share_id": share_id,
            "trip_id": trip_id,
            "title": title,
            "destination": destination,
            "date_range": date_range,
            "owner_uid": uid,
            "owner_username": owner_name,
        }, ensure_ascii=False)
        msg_id = uuid.uuid4().hex
        conn.execute(
            "INSERT INTO companion_messages(id, from_uid, to_uid, kind, text, created_at) VALUES (?, ?, ?, 'trip_card', ?, ?)",
            (msg_id, uid, r_uid, card_payload, now),
        )
        sent_to.append(r_uid)

    row = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    return {"ok": True, "share": _serialize_share(conn, row, uid), "sent_to": sent_to}


def apply_trip_collab(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    share_id = str(body.get("share_id") or "").strip()
    share = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    if not share or not share["active"]:
        raise CompanionProblem(410, "share_closed", "该旅行卡片已关闭分享或已被删除。")
    if share["owner_uid"] == uid:
        return {"ok": True, "role": "owner", "share": _serialize_share(conn, share, uid)}
    user_info = _user_summary(conn, uid)
    username = user_info["username"] if user_info else f"UID {uid}"
    existing = conn.execute(
        "SELECT role FROM trip_collaborators WHERE share_id = ? AND uid = ?",
        (share_id, uid),
    ).fetchone()
    if existing and existing["role"] in ("edit", "view"):
        return {"ok": True, "role": existing["role"], "share": _serialize_share(conn, share, uid)}
    now = _now()
    conn.execute(
        "INSERT INTO trip_collaborators(share_id, uid, username, role, revoked_notified, updated_at) "
        "VALUES (?, ?, ?, 'pending', 0, ?) "
        "ON CONFLICT(share_id, uid) DO UPDATE SET role='pending', username=excluded.username, revoked_notified=0, updated_at=excluded.updated_at",
        (share_id, uid, username, now),
    )
    return {"ok": True, "role": "pending", "share": _serialize_share(conn, share, uid)}


def manage_trip_collab(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    share_id = str(body.get("share_id") or "").strip()
    action = str(body.get("action") or "").strip().lower()
    target_uid = str(body.get("target_uid") or "").strip()
    share = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    if not share:
        raise CompanionProblem(404, "share_not_found", "未找到共享记录。")
    now = _now()
    if action == "leave":
        if share["owner_uid"] == uid:
            raise CompanionProblem(400, "owner_cannot_leave", "创建者不能退出自己的旅行，请选择关闭共享。")
        conn.execute(
            "UPDATE trip_collaborators SET role='revoked', revoked_notified=1, updated_at=? WHERE share_id=? AND uid=?",
            (now, share_id, uid),
        )
        conn.execute("UPDATE trip_shares SET version = version + 1, updated_at=? WHERE share_id=?", (now, share_id))
        updated = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
        return {"ok": True, "share": _serialize_share(conn, updated, uid)}

    if share["owner_uid"] != uid:
        raise CompanionProblem(403, "not_owner", "只有旅行创建者可以管理协作权限。")
    if action == "close":
        conn.execute(
            "UPDATE trip_shares SET active=0, status_reason='closed', trip_json=NULL, ledger_json=NULL, updated_at=? WHERE share_id=?",
            (now, share_id),
        )
        conn.execute(
            "UPDATE trip_collaborators SET role='revoked', revoked_notified=0, updated_at=? WHERE share_id=?",
            (now, share_id),
        )
    elif action in ("approve_edit", "set_edit", "approve_view", "set_view"):
        if not target_uid:
            raise CompanionProblem(400, "missing_target", "缺少协作者 UID。")
        new_role = "edit" if action.endswith("edit") else "view"
        target_info = _user_summary(conn, target_uid)
        if not target_info:
            raise CompanionProblem(404, "user_not_found", "未找到该协作者。")
        conn.execute(
            "INSERT INTO trip_collaborators(share_id, uid, username, role, revoked_notified, updated_at) "
            "VALUES (?, ?, ?, ?, 0, ?) "
            "ON CONFLICT(share_id, uid) DO UPDATE SET role=excluded.role, username=excluded.username, revoked_notified=0, updated_at=excluded.updated_at",
            (share_id, target_uid, target_info["username"], new_role, now),
        )
        conn.execute("UPDATE trip_shares SET version = version + 1, updated_at=? WHERE share_id=?", (now, share_id))
    elif action == "remove":
        if not target_uid:
            raise CompanionProblem(400, "missing_target", "缺少协作者 UID。")
        conn.execute(
            "UPDATE trip_collaborators SET role='revoked', revoked_notified=0, updated_at=? WHERE share_id=? AND uid=?",
            (now, share_id, target_uid),
        )
        conn.execute("UPDATE trip_shares SET version = version + 1, updated_at=? WHERE share_id=?", (now, share_id))
    else:
        raise CompanionProblem(400, "invalid_action", "不支持的管理操作。")
    updated = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    return {"ok": True, "share": _serialize_share(conn, updated, uid)}


def push_trip_update(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    share_id = str(body.get("share_id") or "").strip()
    share = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    if not share or not share["active"]:
        raise CompanionProblem(410, "share_closed", "该旅行卡片已关闭分享或已被删除。")
    is_owner = share["owner_uid"] == uid
    if not is_owner:
        collab = conn.execute(
            "SELECT role FROM trip_collaborators WHERE share_id = ? AND uid = ?",
            (share_id, uid),
        ).fetchone()
        if not collab or collab["role"] != "edit":
            raise CompanionProblem(403, "view_only", "当前权限为仅查看，无法修改协作旅行。")
    now = _now()
    version = int(share["version"]) + 1
    trip_json = body.get("trip_json") if isinstance(body.get("trip_json"), str) else share["trip_json"]
    if "ledger_json" in body:
        raw_ledger = body.get("ledger_json")
        ledger_json = raw_ledger if (isinstance(raw_ledger, str) and raw_ledger.strip()) else None
    else:
        ledger_json = share["ledger_json"]
    title = str(body.get("title") or share["title"]).strip()[:120]
    destination = str(body.get("destination") or share["destination"]).strip()[:120]
    date_range = str(body.get("date_range") or share["date_range"]).strip()[:80]
    conn.execute(
        "UPDATE trip_shares SET title=?, destination=?, date_range=?, trip_json=?, ledger_json=?, version=?, updated_at=? WHERE share_id=?",
        (title, destination, date_range, trip_json, ledger_json, version, now, share_id),
    )
    updated = conn.execute("SELECT * FROM trip_shares WHERE share_id = ?", (share_id,)).fetchone()
    return {"ok": True, "share": _serialize_share(conn, updated, uid)}


def revoke_trip(conn, uid: str, body: dict) -> dict:
    touch_presence(conn, uid)
    trip_id = str(body.get("trip_id") or "").strip()
    reason = str(body.get("reason") or "deleted").strip().lower()
    if reason not in ("deleted", "archived", "closed"):
        reason = "deleted"
    rows = conn.execute(
        "SELECT share_id FROM trip_shares WHERE trip_id = ? AND owner_uid = ?",
        (trip_id, uid),
    ).fetchall()
    now = _now()
    for r in rows:
        sid = r["share_id"]
        conn.execute(
            "UPDATE trip_shares SET active=0, status_reason=?, trip_json=NULL, ledger_json=NULL, updated_at=? WHERE share_id=?",
            (reason, now, sid),
        )
        conn.execute(
            "UPDATE trip_collaborators SET role='revoked', revoked_notified=0, updated_at=? WHERE share_id=?",
            (now, sid),
        )
    return {"ok": True, "revoked_count": len(rows)}


def sync_trips(conn, uid: str) -> dict:
    owned_rows = conn.execute(
        "SELECT * FROM trip_shares WHERE owner_uid = ? AND active = 1 ORDER BY updated_at DESC",
        (uid,),
    ).fetchall()
    joined_rows = conn.execute(
        "SELECT s.* FROM trip_shares s JOIN trip_collaborators c ON c.share_id = s.share_id "
        "WHERE c.uid = ? AND c.role IN ('edit', 'view') AND s.active = 1 ORDER BY s.updated_at DESC",
        (uid,),
    ).fetchall()
    revoked_rows = conn.execute(
        "SELECT s.share_id, s.trip_id, s.status_reason FROM trip_shares s "
        "JOIN trip_collaborators c ON c.share_id = s.share_id "
        "WHERE c.uid = ? AND (c.role = 'revoked' OR s.active = 0) AND c.revoked_notified = 0",
        (uid,),
    ).fetchall()
    revoked_trips = [
        {"share_id": r["share_id"], "trip_id": r["trip_id"], "reason": r["status_reason"] or "revoked"}
        for r in revoked_rows
    ]
    if revoked_rows:
        conn.executemany(
            "UPDATE trip_collaborators SET revoked_notified = 1 WHERE share_id = ? AND uid = ?",
            [(r["share_id"], uid) for r in revoked_rows],
        )
    seen = set()
    shared_trips = []
    for row in list(owned_rows) + list(joined_rows):
        if row["share_id"] in seen:
            continue
        seen.add(row["share_id"])
        shared_trips.append(_serialize_share(conn, row, uid))
    return {"shared_trips": shared_trips, "revoked_trips": revoked_trips}

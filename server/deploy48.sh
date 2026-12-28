#!/usr/bin/env bash
set -euo pipefail
umask 077
test "$(id -un)" = ubuntu || { echo 'Run as ubuntu'; exit 1; }
sudo -n true
work=$(mktemp -d "$HOME/vouser48.XXXXXXXX")
cd "$work"
mkdir -p admin/assets
cat > SHA256SUMS <<'SUMS'
7b2f635fac5b82bff8f2b3c1084896ef8a3b3f344ee237a94128880b12413b87  vouser_ai.py
58ecc1126d44902447daad165e69b6d3b99b0b1051ac0b8d50a1c2610e6f7b05  test_vouser_ai.py
9ee7c2de272e560fbab4a25c1f816cb0cc5e6fe6e2eadc36f50f1d6467fc5ce8  admin/index.html
6c501764440195dc0f2e599e3c6a78c6de9e35edb2fd88787f71f13e89c90483  admin/assets/index-DE4z9_kH.js
b7cd5fa92692a8452ad3c7885025b13d3041a9be87be70644666f0a85773ffeb  admin/assets/index-1GoNm-Gb.css
245f376b1d08af4e474dc187c5541c424bded5e7f2d6cc487c099ea1937e0f50  admin/assets/announce-Ddw3EClf.js
SUMS
base=https://raw.githubusercontent.com/MAXStreng/Vouser/2e515f49b8c7273f332df8db21ac78153ff219d77dde1c1dc151269a0d6a1ff5/server
while read -r hash f; do
  curl --noproxy '*' --retry 3 --connect-timeout 15 -fsSL "$base/$f" -o "$f"
  sed -i 's/\r$//' "$f"
done < SHA256SUMS
sha256sum -c SHA256SUMS
if [ "${1:-}" = --check ]; then exit 0; fi
cd /opt/vouser-api
sha256sum -c - <<'OLD'
647749dfb5200cb4ccc42d6e4aa4f5e605641c8eeefa131f50a0d59e880911a5  vouser_ai.py
e93fb7abf96ce0ef9c8d66172b943e14b7ce0263fece7bf040a8f45c32b03ccf  admin/index.html
e5c658bf39d6281fd86c94bf510c807e33ff46400a36f2a3e74cbdced327e1c3  vouser_server.py
OLD
cd "$work"
target=/opt/vouser-api
backup=$(mktemp -d "$HOME/vouser-backup-48.XXXXXXXX")
echo "Backup: $backup"
sha256sum -c SHA256SUMS
cp -p "$target/vouser_server.py" .
python3 -B -m unittest test_vouser_ai.py > "$backup/tests.log" 2>&1 || { tail -20 "$backup/tests.log"; exit 1; }
tail -5 "$backup/tests.log"
cp -p "$target/vouser_ai.py" "$backup/"
cp -p "$target/admin/index.html" "$backup/"
python3 - "$target" "$backup" <<'PY'
import sqlite3,sys
from pathlib import Path
src = Path(sys.argv[1]) / "vouser.db"
with sqlite3.connect(src.as_uri()+"?mode=ro",uri=True) as db, sqlite3.connect(sys.argv[2]+"/vouser.db") as dest:
 db.backup(dest)
 assert dest.execute("PRAGMA integrity_check").fetchone()[0]=="ok"
PY
rollback() {
  cp -p "$backup/vouser_ai.py" "$target/vouser_ai.py"
  cp -p "$backup/index.html" "$target/admin/index.html"
  sudo -n systemctl restart vouser-api
}
trap rollback ERR
install -m644 admin/assets/* "$target/admin/assets/"
install -m644 vouser_ai.py "$target/vouser_ai.py"
install -m644 admin/index.html "$target/admin/index.html"
sudo -n systemctl restart vouser-api
curl --noproxy "*" --retry 5 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:8080/health
curl --noproxy "*" -fsS http://127.0.0.1:8080/admin/ | grep 'index-DE4z9_kH.js'
cd "$target"
python3 -B - <<'PY'
import vouser_ai,sqlite3
config=vouser_ai.admin_config("vouser.db")
print({key:config[key] for key in ("enabled","has_key","topic_enabled","topic_mode","daily_limit")})
assert config["topic_enabled"] and config["topic_mode"]=="life"
with sqlite3.connect("file:vouser.db?mode=ro",uri=True) as db:
 db.execute("SELECT uid FROM ai_review_rate LIMIT 0")
PY
trap - ERR
sudo -n systemctl is-active vouser-api

echo 'Vouser Build 48 OK'

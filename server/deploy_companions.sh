#!/usr/bin/env bash
set -euo pipefail
umask 077
target=/opt/vouser-api
work=$(mktemp -d "$HOME/vouser-companions.XXXXXXXX")
cd "$work"
cat > SHA256SUMS <<'SUMS'
f9f3db553818559727d3242dd710049e99f74f64b5b83a7980d22da31898a714  vouser_companions.py
6675d0116f464a6ca33f4902bbd115a7aa58b43fb60ac51b18075aace66b1b15  vouser_server.py
86c41fc1e721948fe5bda62658ca0b20a18da9b3b7f49ba04a6272beb9fb075f  test_vouser_companions.py
SUMS
while read -r hash f; do
  curl --noproxy '*' --retry 3 --connect-timeout 15 -fsSL "https://raw.githubusercontent.com/MAXStreng/Vouser/${1:-main}/server/$f" -o "$f"
  sed -i 's/\r$//' "$f"
done < SHA256SUMS
sha256sum -c SHA256SUMS
cp -p "$target/vouser_ai.py" .
python3 -B -m unittest test_vouser_companions.py >tests.log 2>&1 || { tail -20 tests.log; exit 1; }
tail -5 tests.log
sudo -n true
cp -p "$target/vouser_server.py" "$work/vouser_server.py.bak"
if [ -f "$target/vouser_companions.py" ]; then cp -p "$target/vouser_companions.py" "$work/vouser_companions.py.bak"; fi
echo "Backup: $work/vouser_server.py.bak"
rollback() {
  cp -p "$work/vouser_server.py.bak" "$target/vouser_server.py"
  if [ -f "$work/vouser_companions.py.bak" ]; then cp -p "$work/vouser_companions.py.bak" "$target/vouser_companions.py"; fi
  sudo -n systemctl restart vouser-api
}
trap rollback ERR
install -m644 vouser_companions.py "$target/vouser_companions.py"
install -m644 vouser_server.py "$target/vouser_server.py"
sudo -n mkdir -p "$target/companion_files"
sudo -n chmod 700 "$target/companion_files"
sudo -n systemctl restart vouser-api
curl --noproxy '*' --retry 5 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:8080/health
sudo -n systemctl is-active vouser-api
trap - ERR
echo 'Vouser Companions & Collab Server OK'
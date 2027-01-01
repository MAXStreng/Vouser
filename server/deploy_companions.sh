#!/usr/bin/env bash
set -euo pipefail
umask 077
target=/opt/vouser-api
work=$(mktemp -d "$HOME/vouser-companions.XXXXXXXX")
cd "$work"
cat > SHA256SUMS <<'SUMS'
d5fab8728480a23662f96ed44c10f70149f421f2762e2cdf43fc5420e8046330  vouser_ai.py
e836d082e1c7e057763f246c0b1a38244d696aa6877a6842d663f7b7f5987f88  test_vouser_ai.py
6543dd417dc0d1bda8284e9e4beb4642f7a91ddb61adba2746ff4089cdda6df9  vouser_companions.py
6675d0116f464a6ca33f4902bbd115a7aa58b43fb60ac51b18075aace66b1b15  vouser_server.py
86c41fc1e721948fe5bda62658ca0b20a18da9b3b7f49ba04a6272beb9fb075f  test_vouser_companions.py
SUMS
while read -r hash f; do
  curl --noproxy '*' --retry 3 --connect-timeout 15 -fsSL "https://raw.githubusercontent.com/MAXStreng/Vouser/${1:-main}/server/$f" -o "$f"
  sed -i 's/\r$//' "$f"
done < SHA256SUMS
sha256sum -c SHA256SUMS
python3 -B -m unittest test_vouser_companions.py test_vouser_ai.py >tests.log 2>&1 || { tail -25 tests.log; exit 1; }
tail -5 tests.log
sudo -n true
cp -p "$target/vouser_server.py" "$work/vouser_server.py.bak"
if [ -f "$target/vouser_ai.py" ]; then cp -p "$target/vouser_ai.py" "$work/vouser_ai.py.bak"; fi
if [ -f "$target/vouser_companions.py" ]; then cp -p "$target/vouser_companions.py" "$work/vouser_companions.py.bak"; fi
echo "Backup: $work/vouser_server.py.bak"
rollback() {
  cp -p "$work/vouser_server.py.bak" "$target/vouser_server.py"
  if [ -f "$work/vouser_ai.py.bak" ]; then cp -p "$work/vouser_ai.py.bak" "$target/vouser_ai.py"; fi
  if [ -f "$work/vouser_companions.py.bak" ]; then cp -p "$work/vouser_companions.py.bak" "$target/vouser_companions.py"; fi
  sudo -n systemctl restart vouser-api
}
trap rollback ERR
install -m644 vouser_ai.py "$target/vouser_ai.py"
install -m644 vouser_companions.py "$target/vouser_companions.py"
install -m644 vouser_server.py "$target/vouser_server.py"
sudo -n mkdir -p "$target/companion_files"
sudo -n chmod 700 "$target/companion_files"
sudo -n systemctl restart vouser-api
curl --noproxy '*' --retry 5 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:8080/health
sudo -n systemctl is-active vouser-api
trap - ERR

# Ensure Nginx accepts 20 MB base64-encoded uploads (~27 MB JSON body) instead of default 1 MB (HTTP 413)
if command -v nginx >/dev/null 2>&1 && [ -d /etc/nginx/conf.d ]; then
  ngx_conf=/etc/nginx/conf.d/vouser-upload-limit.conf
  echo 'client_max_body_size 32m;' | sudo -n tee "$ngx_conf" >/dev/null
  if sudo -n nginx -t >/dev/null 2>&1; then
    sudo -n systemctl reload nginx
    echo 'Nginx client_max_body_size 32m applied'
  else
    sudo -n rm -f "$ngx_conf"
    echo 'WARNING: nginx -t failed with vouser-upload-limit.conf; please check existing client_max_body_size in /etc/nginx/'
  fi
  overrides=$(sudo -n grep -rn "client_max_body_size" /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null || true)
  if [ -n "$overrides" ]; then
    echo "Nginx client_max_body_size entries:"
    echo "$overrides"
  fi
fi

echo 'Vouser AI + Companions & Collab Server OK'

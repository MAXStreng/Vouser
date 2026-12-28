#!/usr/bin/env bash
set -euo pipefail
umask 077
target=/opt/vouser-api
work=$(mktemp -d "$HOME/vouser52.XXXXXXXX")
cd "$work"
cat > SHA256SUMS <<'SUMS'
33562d0202dcd1cbc1c54f758ff94611a55e36191278e4330fdbff6ab2ae0609  vouser_ai.py
2e195043d3c0594e1494db9a6de39b3b5fd2174834111b250242910198936949  test_vouser_ai.py
SUMS
while read -r hash f; do
  curl --noproxy '*' --retry 3 --connect-timeout 15 -fsSL "https://raw.githubusercontent.com/MAXStreng/Vouser/${1:-main}/server/$f" -o "$f"
  sed -i 's/\r$//' "$f"
done < SHA256SUMS
sha256sum -c SHA256SUMS
cp "$target/vouser_server.py" .
python3 -B -m unittest test_vouser_ai.py >tests.log 2>&1 || { tail -20 tests.log; exit 1; }
tail -5 tests.log
if cmp -s vouser_ai.py "$target/vouser_ai.py"; then echo 'Already updated'; exit 0; fi
echo "7b2f635fac5b82bff8f2b3c1084896ef8a3b3f344ee237a94128880b12413b87  $target/vouser_ai.py" | sha256sum -c -
sudo -n true
cp -p "$target/vouser_ai.py" "$work/original.py"
echo "Backup: $work/original.py"
rollback() {
  cp -p "$work/original.py" "$target/vouser_ai.py"
  sudo -n systemctl restart vouser-api
}
trap rollback ERR
install -m644 vouser_ai.py "$target/vouser_ai.py"
sudo -n systemctl restart vouser-api
curl --noproxy '*' --retry 5 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:8080/health
sudo -n systemctl is-active vouser-api
trap - ERR
echo 'Vouser AI Build 52 OK'

#!/usr/bin/env bash
set -euo pipefail

APP_DIR="/opt/vouser-api"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "==> Installing Vouser API into ${APP_DIR}"
sudo mkdir -p "${APP_DIR}"
sudo cp "${SCRIPT_DIR}/vouser_ai.py" "${APP_DIR}/vouser_ai.py"
sudo cp "${SCRIPT_DIR}/vouser_server.py" "${APP_DIR}/vouser_server.py"
if [ -d "${SCRIPT_DIR}/email_templates" ]; then
  sudo rm -rf "${APP_DIR}/email_templates"
  sudo cp -r "${SCRIPT_DIR}/email_templates" "${APP_DIR}/email_templates"
fi
if [ -d "${SCRIPT_DIR}/admin" ]; then
  sudo rm -rf "${APP_DIR}/admin"
  sudo cp -r "${SCRIPT_DIR}/admin" "${APP_DIR}/admin"
fi
if [ -f "${SCRIPT_DIR}/vouser_secrets.env" ]; then
  sudo cp "${SCRIPT_DIR}/vouser_secrets.env" "${APP_DIR}/vouser_secrets.env"
  sudo chown ubuntu:ubuntu "${APP_DIR}/vouser_secrets.env"
  sudo chmod 600 "${APP_DIR}/vouser_secrets.env"
  echo "==> Installed vouser_secrets.env (chmod 600)"
else
  echo "WARNING: vouser_secrets.env not found next to deploy.sh; create ${APP_DIR}/vouser_secrets.env with API keys!"
fi
sudo chown -R ubuntu:ubuntu "${APP_DIR}"
sudo chmod +x "${APP_DIR}/vouser_server.py"

echo "==> Installing systemd unit"
sudo cp "${SCRIPT_DIR}/vouser-api.service" /etc/systemd/system/vouser-api.service
sudo systemctl daemon-reload
sudo systemctl enable --now vouser-api.service
sudo systemctl restart vouser-api.service

if command -v ufw >/dev/null 2>&1; then
  sudo ufw allow 8080/tcp || true
fi

sleep 1
echo "==> Verifying local health endpoint"
curl -fsS http://127.0.0.1:8080/health && echo ""
echo "==> Done! Make sure port 8080/TCP is open in your cloud Security Group."

#!/usr/bin/env bash
# ==============================================================================
# Script de Instalación Automática para Debian 11 / 12 (VM en Proxmox)
# Sistema: Automatizador de Documentos Hynet (Word .docx + PDF .pdf)
# Uso: sudo bash install_debian.sh
# ==============================================================================
set -euo pipefail

APP_DIR="/opt/automatizador-docs"
SERVICE_NAME="automatizador-docs"
PORT="${PORT:-8000}"

echo "============================================================"
echo " Instalando Automatizador de Documentos en Debian Linux..."
echo "============================================================"

if [ "$EUID" -ne 0 ]; then
  echo "Por favor ejecute este script como root o con sudo: sudo bash install_debian.sh"
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

echo "[1/5] Actualizando repositorios e instalando paquetes base y LibreOffice Writer..."
apt-get update -y
apt-get install -y \
  python3 \
  python3-venv \
  python3-pip \
  libreoffice-writer \
  libreoffice-core \
  libreoffice-common \
  fonts-liberation \
  fonts-liberation2 \
  fonts-dejavu \
  fonts-crosextra-carlito \
  fonts-crosextra-caladea \
  fontconfig \
  ca-certificates \
  curl

# Intentar instalar fuentes Arial/Microsoft si el repositorio contrib está habilitado
if apt-cache show ttf-mscorefonts-installer >/dev/null 2>&1; then
  echo "ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true" | debconf-set-selections
  apt-get install -y ttf-mscorefonts-installer || true
fi
# Equivalencias de fuentes (Calibri/Calibri Light -> Carlito) para PDFs iguales a Word
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "${SRC_DIR}/fonts/99-hynet-fuentes.conf" ]; then cp "${SRC_DIR}/fonts/99-hynet-fuentes.conf" /etc/fonts/conf.d/; fi
fc-cache -f -v >/dev/null 2>&1 || true

echo "[2/5] Copiando archivos del sistema en ${APP_DIR}..."
mkdir -p "${APP_DIR}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "${SCRIPT_DIR}" != "${APP_DIR}" ]; then
  cp -r "${SCRIPT_DIR}/." "${APP_DIR}/"
fi

mkdir -p "${APP_DIR}/templates" "${APP_DIR}/output" "${APP_DIR}/static"
# Base de datos de usuarios/sesiones (SQLite) fuera de APP_DIR: persiste entre actualizaciones
mkdir -p /var/lib/automatizador-docs
chmod 700 /var/lib/automatizador-docs
echo "[3/5] Creando entorno virtual de Python e instalando dependencias..."
python3 -m venv "${APP_DIR}/venv"
"${APP_DIR}/venv/bin/pip" install --upgrade pip
"${APP_DIR}/venv/bin/pip" install -r "${APP_DIR}/requirements.txt"

echo "[4/5] Configurando servicio systemd (${SERVICE_NAME}.service) en puerto ${PORT}..."
cat >/etc/systemd/system/${SERVICE_NAME}.service <<EOF
[Unit]
Description=Automatizador de Documentos Hynet (FastAPI + LibreOffice)
After=network.target

[Service]
Type=simple
User=root
WorkingDirectory=${APP_DIR}
Environment="PATH=${APP_DIR}/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
Environment="DB_PATH=/var/lib/automatizador-docs/hynet.db"
Environment="SESSION_HOURS=12"
ExecStart=${APP_DIR}/venv/bin/uvicorn app:app --host 0.0.0.0 --port ${PORT}
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable "${SERVICE_NAME}"
systemctl restart "${SERVICE_NAME}"

IP_ADDR=$(hostname -I | awk '{print $1}')
echo "============================================================"
echo " ¡INSTALACIÓN COMPLETADA CON ÉXITO!"
echo " Servicio activo: systemctl status ${SERVICE_NAME}"
echo " Acceda desde su navegador en: http://${IP_ADDR}:${PORT}"
echo "============================================================"

#!/usr/bin/env bash
# ==============================================================================
# Script receptor de actualizaciones en la VM Debian (Proxmox)
# Analiza qué componentes cambiaron, aplica la actualización sin perder
# documentos generados (/output) y reinicia el servicio systemd.
# ==============================================================================
set -euo pipefail

APP_DIR="/opt/automatizador-docs"
SERVICE_NAME="automatizador-docs"
STAGING_DIR="${1:-}"

if [ -z "${STAGING_DIR}" ] || [ ! -d "${STAGING_DIR}" ]; then
  echo "[ERROR] Debe indicar el directorio temporal de staging."
  exit 1
fi

echo "------------------------------------------------------------"
echo " Aplicando actualización en ${APP_DIR}..."
echo "------------------------------------------------------------"

# Si el sistema aún no está instalado en /opt/automatizador-docs, ejecutar instalación completa
if [ ! -d "${APP_DIR}/venv" ] || [ ! -f "/etc/systemd/system/${SERVICE_NAME}.service" ]; then
  echo "[INFO] Primera instalación detectada en la VM. Ejecutando instalador completo..."
  chmod +x "${STAGING_DIR}/install_debian.sh"
  bash "${STAGING_DIR}/install_debian.sh"
  rm -rf "${STAGING_DIR}"
  exit 0
fi

# Verificar si requirements.txt cambió para actualizar pip solo si es necesario
REQ_CHANGED=0
if [ -f "${STAGING_DIR}/requirements.txt" ]; then
  if [ ! -f "${APP_DIR}/requirements.txt" ]; then
    REQ_CHANGED=1
  else
    OLD_HASH=$(sha256sum "${APP_DIR}/requirements.txt" | awk '{print $1}')
    NEW_HASH=$(sha256sum "${STAGING_DIR}/requirements.txt" | awk '{print $1}')
    if [ "${OLD_HASH}" != "${NEW_HASH}" ]; then
      REQ_CHANGED=1
    fi
  fi
fi

# Copiar los archivos nuevos/modificados desde staging respetando /output
mkdir -p "${APP_DIR}/templates" "${APP_DIR}/output" "${APP_DIR}/static"
cp -r "${STAGING_DIR}/." "${APP_DIR}/"

chmod +x "${APP_DIR}/install_debian.sh" 2>/dev/null || true
chmod +x "${APP_DIR}/actualizar_en_debian.sh" 2>/dev/null || true

# Migración login: base de datos persistente fuera de APP_DIR + variables en el servicio
mkdir -p /var/lib/automatizador-docs && chmod 700 /var/lib/automatizador-docs
SVC="/etc/systemd/system/${SERVICE_NAME}.service"
if ! grep -q "DB_PATH=" "${SVC}"; then
  echo "[INFO] Agregando DB_PATH y SESSION_HOURS al servicio systemd..."
  sed -i '/^\[Service\]/a Environment="DB_PATH=/var/lib/automatizador-docs/hynet.db"\nEnvironment="SESSION_HOURS=12"' "${SVC}"
fi

if [ "${REQ_CHANGED}" -eq 1 ]; then
  echo "[INFO] Cambios detectados en requirements.txt. Actualizando librerías Python..."
  "${APP_DIR}/venv/bin/pip" install -r "${APP_DIR}/requirements.txt"
else
  echo "[INFO] requirements.txt sin cambios (se omite reinstalación de paquetes)."
fi

echo "[INFO] Reiniciando servicio ${SERVICE_NAME}..."
# Fuentes métricamente compatibles con Word (Calibri/Calibri Light -> Carlito) para los PDF
if ! fc-list | grep -qi carlito; then
  echo "[INFO] Instalando fuentes Carlito/Caladea..."
  apt-get update -y >/dev/null 2>&1 || true
  apt-get install -y fonts-crosextra-carlito fonts-crosextra-caladea >/dev/null 2>&1 || echo "[WARN] No se pudieron instalar las fuentes Carlito/Caladea."
fi
if [ -f "${APP_DIR}/fonts/99-hynet-fuentes.conf" ]; then
  cp "${APP_DIR}/fonts/99-hynet-fuentes.conf" /etc/fonts/conf.d/99-hynet-fuentes.conf
  fc-cache -f >/dev/null 2>&1 || true
fi
systemctl daemon-reload
systemctl restart "${SERVICE_NAME}"

sleep 1
if systemctl is-active --quiet "${SERVICE_NAME}"; then
  echo "[OK] Servicio ${SERVICE_NAME} activo y corriendo correctamente."
else
  echo "[ERROR] El servicio ${SERVICE_NAME} no pudo iniciar. Revise: journalctl -u ${SERVICE_NAME} -n 30"
  exit 1
fi

rm -rf "${STAGING_DIR}"
echo "------------------------------------------------------------"
echo " ¡Actualización aplicada exitosamente en la VM Debian!"
echo "------------------------------------------------------------"

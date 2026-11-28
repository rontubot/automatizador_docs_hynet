# Sistema de login – Procedimiento en la VM Debian

## Qué base de datos se usa
**SQLite**: un único archivo, viene incluido en Python, no requiere instalar ni administrar un servidor (MySQL/PostgreSQL).
Para el volumen de usuarios de este sistema alcanza de sobra.

| Elemento | Ubicación en la VM |
|---|---|
| Base de datos (usuarios + sesiones) | `/var/lib/automatizador-docs/hynet.db` |
| Aplicación | `/opt/automatizador-docs` |

La BD vive **fuera** de `/opt/...`, así las actualizaciones (`SUBIR_ACTUALIZACION_VM.bat`) nunca la pisan.

## Sesión persistente con vencimiento
- Al iniciar sesión se guarda una cookie `HttpOnly` con duración fija (`SESSION_HOURS`, por defecto **12 h**).
- Sobrevive a cerrar el navegador y a reinicios del servicio/VM (la sesión está en la BD).
- Al cumplirse el plazo, la sesión vence y se pide login otra vez.
- Cambiar la contraseña o desactivar un usuario cierra todas sus sesiones.

Para cambiar la duración: `sudo systemctl edit automatizador-docs --full` → `Environment="SESSION_HOURS=8"` → `sudo systemctl restart automatizador-docs`.

## Pasos (una sola vez)
1. Desde Windows, subir la actualización como siempre: `SUBIR_ACTUALIZACION_VM.bat`.
   El script crea `/var/lib/automatizador-docs` y agrega `DB_PATH`/`SESSION_HOURS` al servicio automáticamente.
2. Entrar por SSH a la VM y crear el **primer administrador**:
   ```bash
   cd /opt/automatizador-docs
   sudo DB_PATH=/var/lib/automatizador-docs/hynet.db venv/bin/python crear_admin.py
   ```
   (Sirve también para restablecer la clave de un admin olvidado.)
3. Abrir `http://IP_VM:8000` → login → botón **⚙ Usuarios** (solo visible para admins) para crear el resto de usuarios.

## Respaldo
```bash
sudo sqlite3 /var/lib/automatizador-docs/hynet.db ".backup /root/hynet_backup_$(date +%F).db"
# o simplemente copiar el archivo con el servicio detenido
```

## Recomendado
Si luego se publica por HTTPS (reverse proxy), agregar `Environment="COOKIE_SECURE=1"` al servicio.

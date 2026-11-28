"""
Crea (o restablece) un usuario administrador desde la consola.
Uso en la VM:
  cd /opt/automatizador-docs
  sudo DB_PATH=/var/lib/automatizador-docs/hynet.db venv/bin/python crear_admin.py
"""
import getpass
import sqlite3

import auth

auth.init_db()
username = input("Usuario admin: ").strip()
full_name = input("Nombre completo (opcional): ").strip()
pwd = getpass.getpass("Contraseña (mín. 8): ")
if pwd != getpass.getpass("Repetir contraseña: "):
    raise SystemExit("Las contraseñas no coinciden.")
try:
    auth.create_user(username, pwd, "admin", full_name)
    print(f"[OK] Admin '{username}' creado en {auth.DB_PATH}")
except sqlite3.IntegrityError:
    with auth.db() as c:
        c.execute("UPDATE users SET password_hash=?, role='admin', active=1 WHERE username=?",
                  (auth.hash_password(pwd), username))
    print(f"[OK] '{username}' ya existía: contraseña restablecida y rol admin asignado.")
except ValueError as e:
    raise SystemExit(str(e))

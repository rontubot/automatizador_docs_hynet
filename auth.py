"""
Autenticación Hynet: usuarios + sesiones persistentes en SQLite.

- Base de datos: archivo SQLite (sin servidor). Ruta configurable con DB_PATH.
  En la VM: /var/lib/automatizador-docs/hynet.db (fuera de /opt, no se pisa al actualizar).
- Contraseñas: hash PBKDF2-SHA256 (librería estándar, sin dependencias extra).
- Sesiones: token aleatorio en cookie HttpOnly con Max-Age -> sobrevive al cierre
  del navegador, pero vence a las SESSION_HOURS horas (por defecto 12).
"""
import hashlib
import hmac
import os
import secrets
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel

BASE_DIR = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("DB_PATH", str(BASE_DIR / "data" / "hynet.db")))
SESSION_HOURS = float(os.environ.get("SESSION_HOURS", "12"))
COOKIE_NAME = "hynet_session"
COOKIE_SECURE = os.environ.get("COOKIE_SECURE", "0") == "1"  # poner 1 si se sirve por HTTPS
PBKDF2_ITER = 240_000


def _now() -> datetime:
    return datetime.now(timezone.utc)


@contextmanager
def db():
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    try:
        yield conn
        conn.commit()
    finally:
        conn.close()


def init_db() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    with db() as c:
        c.executescript(
            """
            CREATE TABLE IF NOT EXISTS users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                username TEXT UNIQUE NOT NULL COLLATE NOCASE,
                full_name TEXT NOT NULL DEFAULT '',
                password_hash TEXT NOT NULL,
                role TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('admin','user')),
                active INTEGER NOT NULL DEFAULT 1,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token_hash TEXT PRIMARY KEY,
                user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                created_at TEXT NOT NULL,
                expires_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                doc_id TEXT NOT NULL,
                doc_name TEXT NOT NULL,
                title TEXT NOT NULL,
                form_state TEXT NOT NULL,
                files TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_history_user ON history(user_id, created_at DESC);
            """
        )
        c.execute("DELETE FROM sessions WHERE expires_at < ?", (_now().isoformat(),))
        # Admin inicial opcional por variables de entorno (solo si no hay usuarios)
        u, p = os.environ.get("ADMIN_USER"), os.environ.get("ADMIN_PASSWORD")
        if u and p and c.execute("SELECT COUNT(*) FROM users").fetchone()[0] == 0:
            create_user(u, p, "admin", "Administrador", conn=c)


# ---------------- Contraseñas ----------------
def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, PBKDF2_ITER)
    return f"pbkdf2_sha256${PBKDF2_ITER}${salt.hex()}${dk.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        _, it, salt, h = stored.split("$")
        dk = hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), int(it))
        return hmac.compare_digest(dk.hex(), h)
    except Exception:
        return False


def create_user(username: str, password: str, role: str = "user", full_name: str = "", conn=None) -> None:
    username = username.strip()
    if not username or len(password) < 8:
        raise ValueError("Usuario requerido y contraseña de al menos 8 caracteres.")
    sql = "INSERT INTO users (username, full_name, password_hash, role, created_at) VALUES (?,?,?,?,?)"
    args = (username, full_name.strip(), hash_password(password), role, _now().isoformat())
    if conn is not None:
        conn.execute(sql, args)
    else:
        with db() as c:
            c.execute(sql, args)


# ---------------- Sesiones ----------------
def _token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def get_current_user(request: Request) -> Optional[dict]:
    token = request.cookies.get(COOKIE_NAME)
    if not token:
        return None
    with db() as c:
        row = c.execute(
            """SELECT u.id, u.username, u.full_name, u.role, s.expires_at
               FROM sessions s JOIN users u ON u.id = s.user_id
               WHERE s.token_hash = ? AND u.active = 1""",
            (_token_hash(token),),
        ).fetchone()
    if not row or row["expires_at"] < _now().isoformat():
        return None
    return dict(row)


def require_user(request: Request) -> dict:
    user = get_current_user(request)
    if not user:
        raise HTTPException(status_code=401, detail="Sesión no válida o expirada.")
    return user


def require_admin(user: dict = Depends(require_user)) -> dict:
    if user["role"] != "admin":
        raise HTTPException(status_code=403, detail="Solo administradores.")
    return user


# ---------------- API ----------------
router = APIRouter(prefix="/api/auth")


class LoginIn(BaseModel):
    username: str
    password: str


class NewUserIn(BaseModel):
    username: str
    password: str
    full_name: str = ""
    role: str = "user"


class UpdateUserIn(BaseModel):
    active: Optional[bool] = None
    password: Optional[str] = None
    role: Optional[str] = None


@router.post("/login")
def login(data: LoginIn, response: Response):
    with db() as c:
        row = c.execute(
            "SELECT id, password_hash, active FROM users WHERE username = ?", (data.username.strip(),)
        ).fetchone()
        if not row or not row["active"] or not verify_password(data.password, row["password_hash"]):
            raise HTTPException(status_code=401, detail="Usuario o contraseña incorrectos.")
        token = secrets.token_urlsafe(32)
        now = _now()
        c.execute(
            "INSERT INTO sessions VALUES (?,?,?,?)",
            (_token_hash(token), row["id"], now.isoformat(), (now + timedelta(hours=SESSION_HOURS)).isoformat()),
        )
    response.set_cookie(
        COOKIE_NAME, token, max_age=int(SESSION_HOURS * 3600),
        httponly=True, samesite="lax", secure=COOKIE_SECURE, path="/",
    )
    return {"status": "ok"}


@router.post("/logout")
def logout(request: Request, response: Response):
    token = request.cookies.get(COOKIE_NAME)
    if token:
        with db() as c:
            c.execute("DELETE FROM sessions WHERE token_hash = ?", (_token_hash(token),))
    response.delete_cookie(COOKIE_NAME, path="/")
    response.headers["Clear-Site-Data"] = '"cache"'
    return {"status": "ok"}


@router.get("/me")
def me(user: dict = Depends(require_user)):
    return user


@router.get("/users")
def list_users(_: dict = Depends(require_admin)):
    with db() as c:
        rows = c.execute("SELECT id, username, full_name, role, active, created_at FROM users ORDER BY username").fetchall()
    return [dict(r) for r in rows]


@router.post("/users")
def add_user(data: NewUserIn, _: dict = Depends(require_admin)):
    if data.role not in ("admin", "user"):
        raise HTTPException(400, "Rol inválido.")
    try:
        create_user(data.username, data.password, data.role, data.full_name)
    except ValueError as e:
        raise HTTPException(400, str(e))
    except sqlite3.IntegrityError:
        raise HTTPException(409, "Ese usuario ya existe.")
    return {"status": "ok"}


@router.patch("/users/{user_id}")
def update_user(user_id: int, data: UpdateUserIn, admin: dict = Depends(require_admin)):
    if user_id == admin["id"] and (data.active is False or data.role == "user"):
        raise HTTPException(400, "No puede desactivarse ni quitarse el rol admin a sí mismo.")
    with db() as c:
        if data.active is not None:
            c.execute("UPDATE users SET active = ? WHERE id = ?", (int(data.active), user_id))
            if not data.active:
                c.execute("DELETE FROM sessions WHERE user_id = ?", (user_id,))
        if data.role in ("admin", "user"):
            c.execute("UPDATE users SET role = ? WHERE id = ?", (data.role, user_id))
        if data.password:
            if len(data.password) < 8:
                raise HTTPException(400, "La contraseña debe tener al menos 8 caracteres.")
            c.execute("UPDATE users SET password_hash = ? WHERE id = ?", (hash_password(data.password), user_id))
            c.execute("DELETE FROM sessions WHERE user_id = ?", (user_id,))
    return {"status": "ok"}

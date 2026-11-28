"""Historial de documentos generados por cada usuario (SQLite, misma BD que el login)."""
import json
from datetime import datetime, timezone
from typing import Any, Dict, List

from fastapi import APIRouter, Depends, HTTPException

from auth import db, require_user

router = APIRouter(prefix="/api/history")
MAX_PER_USER = 200


def save_history(user_id: int, doc_id: str, doc_name: str, title: str,
                 form_state: Dict[str, Any], files: List[Dict[str, Any]]) -> None:
    slim = [{k: f.get(k) for k in ("friendly_name", "docx_url", "docx_filename", "pdf_url", "pdf_filename")} for f in files]
    with db() as c:
        c.execute(
            "INSERT INTO history (user_id, doc_id, doc_name, title, form_state, files, created_at) VALUES (?,?,?,?,?,?,?)",
            (user_id, doc_id, doc_name, title, json.dumps(form_state, ensure_ascii=False),
             json.dumps(slim, ensure_ascii=False), datetime.now(timezone.utc).isoformat()),
        )
        # Conservar solo los últimos MAX_PER_USER registros por usuario
        c.execute(
            """DELETE FROM history WHERE user_id = ? AND id NOT IN
               (SELECT id FROM history WHERE user_id = ? ORDER BY id DESC LIMIT ?)""",
            (user_id, user_id, MAX_PER_USER),
        )


@router.get("")
def list_history(user: dict = Depends(require_user)):
    with db() as c:
        rows = c.execute(
            "SELECT id, doc_id, doc_name, title, files, created_at FROM history WHERE user_id = ? ORDER BY id DESC",
            (user["id"],),
        ).fetchall()
    return [{**dict(r), "files": json.loads(r["files"])} for r in rows]


@router.get("/{item_id}")
def get_history(item_id: int, user: dict = Depends(require_user)):
    with db() as c:
        r = c.execute("SELECT * FROM history WHERE id = ? AND user_id = ?", (item_id, user["id"])).fetchone()
    if not r:
        raise HTTPException(404, "Registro no encontrado.")
    return {**dict(r), "form_state": json.loads(r["form_state"]), "files": json.loads(r["files"])}


@router.delete("/{item_id}")
def delete_history(item_id: int, user: dict = Depends(require_user)):
    with db() as c:
        c.execute("DELETE FROM history WHERE id = ? AND user_id = ?", (item_id, user["id"]))
    return {"status": "ok"}

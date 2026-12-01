import json
import re
import uuid
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi import Request
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

import auth
import history
from doc_engine import convert_docx_to_pdf, generate_docx

BASE_DIR = Path(__file__).resolve().parent
CATALOG_PATH = BASE_DIR / "catalog.json"
TEMPLATES_DIR = BASE_DIR / "templates"
OUTPUT_DIR = BASE_DIR / "output"
STATIC_DIR = BASE_DIR / "static"

TEMPLATES_DIR.mkdir(parents=True, exist_ok=True)
OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

app = FastAPI(
    title="Hynet - Automatizador de Documentos",
    description="Sistema de generación automatizada de MOPs y documentos técnicos en Word y PDF",
    version="1.1.0",
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)

auth.init_db()
app.include_router(auth.router)
app.include_router(history.router)

# Recursos accesibles sin sesión (pantalla de login y sus assets)
PUBLIC_PATHS = {"/login.html", "/login.js", "/styles.css", "/api/auth/login", "/api/auth/logout"}
SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "same-origin",
}


def _no_store(response):
    # Nada protegido debe quedar en caché del navegador (ni con "atrás" tras cerrar sesión)
    response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, private"
    response.headers["Pragma"] = "no-cache"
    response.headers["Expires"] = "0"
    for k, v in SECURITY_HEADERS.items():
        response.headers[k] = v
    return response


@app.middleware("http")
async def auth_guard(request: Request, call_next):
    path = request.url.path
    if path.startswith("/img/"):
        return await call_next(request)
    user = auth.get_current_user(request)
    if path in PUBLIC_PATHS:
        # Con sesión válida, la pantalla de login lleva directo a la aplicación
        if path == "/login.html" and user:
            return _no_store(RedirectResponse("/", status_code=302))
        return _no_store(await call_next(request))
    if not user:
        if path.startswith("/api/"):
            return _no_store(JSONResponse({"detail": "Sesión no válida o expirada."}, status_code=401))
        return _no_store(RedirectResponse("/login.html", status_code=302))
    if path in ("/admin.html", "/admin.js") and user["role"] != "admin":
        return _no_store(RedirectResponse("/", status_code=302))
    request.state.user = user
    return _no_store(await call_next(request))


class GenerateRequest(BaseModel):
    doc_id: str
    data: Dict[str, Any]
    form_state: Dict[str, Any] = {}
    generate_pdf: bool = True


def load_catalog() -> Dict[str, Any]:
    if not CATALOG_PATH.exists():
        return {"documents": []}
    with open(CATALOG_PATH, "r", encoding="utf-8") as f:
        return json.load(f)


def save_catalog(catalog_data: Dict[str, Any]) -> None:
    with open(CATALOG_PATH, "w", encoding="utf-8") as f:
        json.dump(catalog_data, f, ensure_ascii=False, indent=2)


def sanitize_filename(text: str) -> str:
    clean = re.sub(r"[^A-Za-z0-9_\-\.]", "_", text.strip())
    return re.sub(r"_+", "_", clean).strip("_") or "DOCUMENTO"


@app.get("/api/catalog")
def get_catalog():
    return load_catalog()


@app.post("/api/generate")
def generate_document(req: GenerateRequest, request: Request):
    catalog = load_catalog()
    doc_def = next((d for d in catalog.get("documents", []) if d["id"] == req.doc_id), None)
    if not doc_def:
        raise HTTPException(status_code=404, detail=f"Documento '{req.doc_id}' no encontrado en el catálogo.")

    template_path = TEMPLATES_DIR / doc_def["template_file"]
    if not template_path.exists():
        raise HTTPException(
            status_code=404,
            detail=f"Archivo de plantilla '{doc_def['template_file']}' no encontrado en /templates.",
        )

    def cond_met(cond: str) -> bool:
        neg = "!=" in cond
        ckey, _, cval = cond.partition("!=" if neg else "=")
        cur = str(req.data.get(ckey) or "").strip()
        if not cval:
            return bool(cur)
        return (cur != cval) if neg else (cur == cval)

    # Validar campos requeridos y mínimo de equipos en listas (ej. HA = mínimo 2)
    for field in doc_def.get("fields", []):
        key = field["key"]
        val = req.data.get(key)
        if field.get("show_if") and not cond_met(field["show_if"]):
            continue  # campo oculto para la opción elegida
        if field.get("type") == "table":
            cols = field.get("columns", [])
            label_keys = {c["key"] for c in cols if c.get("label_col")}
            data_keys = [c["key"] for c in cols if c["key"] not in label_keys] or [c["key"] for c in cols]
            rows = []
            for row in val if isinstance(val, list) else []:
                if not isinstance(row, dict):
                    continue
                clean = {c["key"]: str(row.get(c["key"]) or "").strip() for c in cols}
                # Fila opcional sin datos -> se elimina del documento
                if any(clean[k] for k in data_keys):
                    rows.append(clean)
            # Tablas numeradas (ej. pasos): anteponer "1. ", "2. ", ... a la primera columna
            if field.get("numbered") and cols:
                first = cols[0]["key"]
                for n, row in enumerate(rows, start=1):
                    text = re.sub(r"^\s*\d+\s*[\.\)\-:]\s*", "", row[first])
                    row[first] = f"{n}. {text}"
            req.data[key] = rows or [{}]
            continue
        if field.get("type") == "list":
            min_items = int(field.get("min_items", 1))
            items = [str(x).strip() for x in (val if isinstance(val, list) else []) if str(x).strip()]
            if len(items) < min_items:
                raise HTTPException(
                    status_code=400,
                    detail=f"El campo '{field['label']}' requiere como mínimo {min_items} elementos (recibidos: {len(items)}).",
                )
            req.data[key] = items
        elif field.get("required"):
            if val is None or str(val).strip() == "":
                raise HTTPException(
                    status_code=400,
                    detail=f"El campo '{field['label']}' es obligatorio.",
                )
        cond = field.get("required_if")
        if cond and cond_met(cond) and str(val or "").strip() == "":
            raise HTTPException(status_code=400, detail=f"El campo '{field['label']}' es obligatorio para la opción seleccionada.")
        if field.get("type") not in ("list", "table") and "empty_value" in field:
            if val is None or str(val).strip() == "":
                req.data[key] = field["empty_value"]

    def fill_name(tpl: str, values: Dict[str, Any]) -> str:
        return re.sub(r"\{([A-Z_]+)\}", lambda m: str(values.get(m.group(1)) or m.group(1)), tpl).strip()

    # Variables derivadas de la plataforma (singular / plural / mayúsculas)
    plat = str(req.data.get("PLATAFORMA") or "").strip()
    if plat:
        req.data["PLATAFORMA_PLURAL"] = PLATAFORMA_PLURAL.get(plat, plat)
        req.data["PLATAFORMA_MAYUS"] = plat.upper()
        req.data["PLATAFORMA_MAYUS_PLURAL"] = req.data["PLATAFORMA_PLURAL"].upper()

    # Variantes (ej. HA "1 equipo por ventana" -> genera MOP Ventana 1 y Ventana 2)
    variants = [{"suffix": "", "set": {}}]
    vb = doc_def.get("variants_by")
    if vb:
        variants = vb.get("options", {}).get(str(req.data.get(vb["field"]) or ""), variants)

    files = []
    for variant in variants:
        vdata = dict(req.data)
        vdata.update(variant.get("set", {}))
        # "copy": {"DESTINO": "ORIGEN"} -> ej. la Ventana 2 usa VENTANA2_FECHA como VENTANA_FECHA
        for dst, src in variant.get("copy", {}).items():
            if str(req.data.get(src) or "").strip():
                vdata[dst] = req.data[src]
        files.append(_render_one(doc_def, template_path, vdata, req.generate_pdf,
                                 fill_name(doc_def.get("friendly_name_template", "MOP - {CLIENTE} {CASO}"), vdata) + variant.get("suffix", "")))

    result = dict(files[0])
    result["status"] = "ok"
    result["files"] = files
    user = getattr(request.state, "user", None)
    if user and req.form_state:
        try:
            history.save_history(user["id"], doc_def["id"], doc_def.get("name", doc_def["id"]),
                                 files[0]["friendly_name"], req.form_state, files)
        except Exception:
            pass  # el historial nunca debe impedir la descarga del documento
    return result


PLATAFORMA_PLURAL = {
    "vCMP Guest": "vCMP Guests",
    "Tenant": "Tenants",
    "F5 VE": "F5 VE",
    "equipo iSeries": "equipos iSeries",
    "chasis VIPRION": "chasis VIPRION",
}


def _render_one(doc_def: Dict[str, Any], template_path: Path, data: Dict[str, Any], generate_pdf: bool, friendly_name: str) -> Dict[str, Any]:
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    short_id = uuid.uuid4().hex[:6]
    base_name = f"{sanitize_filename(friendly_name)}_{timestamp}_{short_id}"

    docx_filename = f"{base_name}.docx"
    pdf_filename = f"{base_name}.pdf"

    docx_out = OUTPUT_DIR / docx_filename
    pdf_out = OUTPUT_DIR / pdf_filename

    try:
        generate_docx(template_path=template_path, output_docx_path=docx_out, data=data)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Error al generar archivo Word: {exc}")

    pdf_ready = False
    pdf_error = None
    if generate_pdf:
        try:
            convert_docx_to_pdf(docx_path=docx_out, output_pdf_path=pdf_out)
            pdf_ready = pdf_out.exists()
        except Exception as exc:
            pdf_error = str(exc)

    return {
        "friendly_name": friendly_name,
        "docx_url": f"/api/download/{docx_filename}",
        "docx_filename": f"{friendly_name}.docx",
        "pdf_ready": pdf_ready,
        "pdf_url": f"/api/download/{pdf_filename}" if pdf_ready else None,
        "pdf_filename": f"{friendly_name}.pdf" if pdf_ready else None,
        "pdf_error": pdf_error,
    }


@app.get("/api/download/{filename}")
def download_file(filename: str, download_as: str = ""):
    safe_name = Path(filename).name
    file_path = OUTPUT_DIR / safe_name
    if not file_path.exists():
        raise HTTPException(status_code=404, detail="Archivo no encontrado.")

    media_type = (
        "application/pdf"
        if safe_name.lower().endswith(".pdf")
        else "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    )
    out_name = download_as.strip() if download_as.strip() else safe_name
    return FileResponse(path=file_path, media_type=media_type, filename=out_name)


app.mount("/", StaticFiles(directory=str(STATIC_DIR), html=True), name="static")

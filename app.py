import json
import re
import uuid
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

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
    version="1.0.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


class GenerateRequest(BaseModel):
    doc_id: str
    data: Dict[str, Any]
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
def generate_document(req: GenerateRequest):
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

    # Validar campos requeridos y mínimo de equipos en listas (ej. HA = mínimo 2)
    for field in doc_def.get("fields", []):
        key = field["key"]
        val = req.data.get(key)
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
        if field.get("type") not in ("list", "table") and "empty_value" in field:
            if val is None or str(val).strip() == "":
                req.data[key] = field["empty_value"]

    def fill_name(tpl: str) -> str:
        return re.sub(r"\{([A-Z_]+)\}", lambda m: str(req.data.get(m.group(1)) or m.group(1)), tpl).strip()

    friendly_name = fill_name(doc_def.get("friendly_name_template", "MOP - {CLIENTE} {CASO}"))
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    short_id = uuid.uuid4().hex[:6]
    base_name = f"{sanitize_filename(friendly_name)}_{timestamp}_{short_id}"

    docx_filename = f"{base_name}.docx"
    pdf_filename = f"{base_name}.pdf"

    docx_out = OUTPUT_DIR / docx_filename
    pdf_out = OUTPUT_DIR / pdf_filename

    try:
        generate_docx(template_path=template_path, output_docx_path=docx_out, data=req.data)
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Error al generar archivo Word: {exc}")

    pdf_ready = False
    pdf_error = None
    if req.generate_pdf:
        try:
            convert_docx_to_pdf(docx_path=docx_out, output_pdf_path=pdf_out)
            pdf_ready = pdf_out.exists()
        except Exception as exc:
            pdf_error = str(exc)

    return {
        "status": "ok",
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

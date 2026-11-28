import copy
import os
import platform
import re
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any, Dict, List, Optional
import xml.etree.ElementTree as ET

W_NS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
XML_NS = "http://www.w3.org/XML/1998/namespace"


def _consolidate_placeholder_runs(p_elem: ET.Element) -> None:
    """
    Si el usuario edita una plantilla en Word y escribe {{CAMPO}}, Word suele
    dividir el texto en varios nodos <w:r> (por ejemplo '{{', 'CAMPO', '}}').
    Esta función detecta si el texto combinado del párrafo contiene '{{...}}'
    dividido entre runs y los consolida conservando el formato (<w:rPr>) del primer run.
    """
    # Eliminar marcas de corrector ortográfico (<w:proofErr>) que parten runs
    for child in list(p_elem):
        if child.tag == f"{{{W_NS}}}proofErr":
            p_elem.remove(child)

    runs = [c for c in p_elem if c.tag == f"{{{W_NS}}}r"]
    if not runs:
        return

    full_text = "".join(
        t.text or ""
        for r in runs
        for t in r.findall(f"{{{W_NS}}}t")
    )
    if "{{" not in full_text or "}}" not in full_text:
        return

    # Verificar si algún marcador está partido entre varios runs
    any_split = False
    for match in re.finditer(r"\{\{[A-Za-z0-9_\.]+\}\}", full_text):
        marker = match.group(0)
        if not any(
            marker in "".join(t.text or "" for t in r.findall(f"{{{W_NS}}}t"))
            for r in runs
        ):
            any_split = True
            break

    if not any_split:
        return

    # Consolidar todo el texto del párrafo en el primer run con <w:t>
    first_run = runs[0]
    t_nodes = first_run.findall(f"{{{W_NS}}}t")
    if not t_nodes:
        t_node = ET.SubElement(first_run, f"{{{W_NS}}}t")
    else:
        t_node = t_nodes[0]
        for extra_t in t_nodes[1:]:
            first_run.remove(extra_t)

    t_node.text = full_text
    t_node.set(f"{{{XML_NS}}}space", "preserve")

    for r in runs[1:]:
        p_elem.remove(r)


def _replace_text_in_paragraph(p_elem: ET.Element, text_replacements: Dict[str, str]) -> None:
    """Reemplaza marcadores {{CLAVE}} dentro de un párrafo <w:p> conservando su estilo."""
    _consolidate_placeholder_runs(p_elem)
    for t_node in p_elem.findall(f".//{{{W_NS}}}t"):
        if not t_node.text:
            continue
        updated = t_node.text
        changed = False
        for key, val in text_replacements.items():
            placeholder = f"{{{{{key}}}}}"
            if placeholder in updated:
                updated = updated.replace(placeholder, val)
                changed = True
        if changed:
            t_node.text = updated
            t_node.set(f"{{{XML_NS}}}space", "preserve")
            if "\n" in updated:
                _split_newlines(p_elem, t_node)


def _split_newlines(p_elem: ET.Element, t_node: ET.Element) -> None:
    """Convierte saltos de línea del texto en <w:br/> dentro del mismo run (textos multilínea)."""
    run = next((r for r in p_elem.iter(f"{{{W_NS}}}r") if t_node in list(r)), None)
    if run is None:
        return
    parts = (t_node.text or "").replace("\r\n", "\n").split("\n")
    t_node.text = parts[0]
    pos = list(run).index(t_node)
    for part in parts[1:]:
        br = ET.Element(f"{{{W_NS}}}br")
        nt = ET.Element(f"{{{W_NS}}}t")
        nt.text = part
        nt.set(f"{{{XML_NS}}}space", "preserve")
        run.insert(pos + 1, br)
        run.insert(pos + 2, nt)
        pos += 2


def _expand_list_placeholders_in_parent(parent_elem: ET.Element, list_replacements: Dict[str, List[str]]) -> None:
    """
    Busca párrafos hijos <w:p> que contengan un marcador de lista (ej. {{EQUIPOS_LISTA}})
    y clona el párrafo <w:p> (con sus viñetas y estilos exactos) por cada elemento de la lista.
    """
    children = list(parent_elem)
    for idx, child in enumerate(children):
        if child.tag == f"{{{W_NS}}}p":
            _consolidate_placeholder_runs(child)
            p_text = "".join(t.text or "" for t in child.findall(f".//{{{W_NS}}}t"))
            matched_key = None
            for key in list_replacements:
                if f"{{{{{key}}}}}" in p_text:
                    matched_key = key
                    break

            if matched_key is not None:
                items = [str(item).strip() for item in list_replacements[matched_key] if str(item).strip()]
                if not items:
                    items = ["-"]
                insert_pos = list(parent_elem).index(child)
                for offset, item_val in enumerate(items):
                    cloned_p = copy.deepcopy(child)
                    _replace_text_in_paragraph(cloned_p, {matched_key: item_val})
                    parent_elem.insert(insert_pos + offset, cloned_p)
                parent_elem.remove(child)
        else:
            # Recorrer recursivamente contenedores (ej. w:body, w:txbxContent, w:tc)
            _expand_list_placeholders_in_parent(child, list_replacements)


def _expand_table_rows_in_parent(parent_elem: ET.Element, table_replacements: Dict[str, List[Dict[str, Any]]]) -> None:
    """
    Busca filas <w:tr> que contengan marcadores de tabla (ej. {{CONTACTOS.NOMBRE}})
    y clona la fila (con bordes, sombreado y estilos exactos) por cada registro recibido.
    """
    for child in list(parent_elem):
        if child.tag == f"{{{W_NS}}}tr":
            for p in child.findall(f".//{{{W_NS}}}p"):
                _consolidate_placeholder_runs(p)
            row_text = "".join(t.text or "" for t in child.findall(f".//{{{W_NS}}}t"))
            matched_key = next((k for k in table_replacements if f"{{{{{k}." in row_text), None)
            if matched_key is None:
                continue
            rows = table_replacements[matched_key] or [{}]
            insert_pos = list(parent_elem).index(child)
            cols = set(re.findall(r"\{\{" + re.escape(matched_key) + r"\.([A-Za-z0-9_]+)\}\}", row_text))
            for offset, row in enumerate(rows):
                cloned = copy.deepcopy(child)
                repl = {}
                for col in cols:
                    val = row.get(col, "") if isinstance(row, dict) else ""
                    val = "" if val is None else str(val).strip()
                    repl[f"{matched_key}.{col}"] = val or "-"
                for p in cloned.findall(f".//{{{W_NS}}}p"):
                    _replace_text_in_paragraph(p, repl)
                parent_elem.insert(insert_pos + offset, cloned)
            parent_elem.remove(child)
        else:
            _expand_table_rows_in_parent(child, table_replacements)


COND_RE = re.compile(r"\[\[(IF|IFNOT):([A-Za-z0-9_]+)\]\]")


def _is_truthy(val: Any) -> bool:
    if isinstance(val, list):
        return len(val) > 0
    return str(val or "").strip().lower() not in ("", "0", "false", "no", "off")


def _apply_conditionals(root: ET.Element, data: Dict[str, Any]) -> None:
    """
    Párrafos condicionales: si un párrafo contiene [[IF:CLAVE]] se conserva solo cuando
    data[CLAVE] es verdadero (ej. casilla tildada); con [[IFNOT:CLAVE]] ocurre lo contrario.
    El marcador se elimina del texto final.
    """
    parent_map = {child: parent for parent in root.iter() for child in parent}
    for p_elem in list(root.iter(f"{{{W_NS}}}p")):
        t_nodes = p_elem.findall(f".//{{{W_NS}}}t")
        full = "".join(t.text or "" for t in t_nodes)
        conds = COND_RE.findall(full)
        if not conds:
            continue
        keep = all(_is_truthy(data.get(key)) == (kind == "IF") for kind, key in conds)
        if not keep:
            parent = parent_map.get(p_elem)
            if parent is not None:
                parent.remove(p_elem)
            continue
        for t in t_nodes:
            if t.text and "[[" in t.text:
                t.text = COND_RE.sub("", t.text)


def _process_xml_bytes(xml_bytes: bytes, data: Dict[str, Any]) -> bytes:
    """
    Procesa un archivo XML de Word (document.xml, header, footer) reemplazando
    tanto listas dinámicas como campos de texto simple, sin alterar namespaces ni diseño.
    """
    # Extraer y registrar todos los namespaces del XML original para no perder prefijos
    xml_str = xml_bytes.decode("utf-8")
    for prefix, uri in re.findall(r'xmlns:([A-Za-z0-9_]+)="([^"]+)"', xml_str):
        try:
            ET.register_namespace(prefix, uri)
        except ValueError:
            pass

    root = ET.fromstring(xml_bytes)
    _apply_conditionals(root, data)

    text_replacements: Dict[str, str] = {}
    list_replacements: Dict[str, List[str]] = {}
    table_replacements: Dict[str, List[Dict[str, Any]]] = {}

    for k, v in data.items():
        if isinstance(v, list) and any(isinstance(i, dict) for i in v):
            table_replacements[k] = [i for i in v if isinstance(i, dict)]
        elif isinstance(v, list):
            list_replacements[k] = [str(i) for i in v]
        else:
            text_replacements[k] = "" if v is None else str(v)

    if table_replacements:
        _expand_table_rows_in_parent(root, table_replacements)

    if list_replacements:
        _expand_list_placeholders_in_parent(root, list_replacements)

    if text_replacements:
        for p_elem in root.findall(f".//{{{W_NS}}}p"):
            _replace_text_in_paragraph(p_elem, text_replacements)

    out_bytes = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    return out_bytes


def generate_docx(template_path: Path, output_docx_path: Path, data: Dict[str, Any]) -> Path:
    """
    Genera un nuevo archivo .docx a partir de template_path reemplazando los campos
    indicados en `data` y preservando el 100% de la línea gráfica del documento.
    """
    output_docx_path.parent.mkdir(parents=True, exist_ok=True)
    target_xml_files = {
        "word/document.xml",
        "word/header1.xml",
        "word/header2.xml",
        "word/header3.xml",
        "word/header4.xml",
        "word/footer1.xml",
        "word/footer2.xml",
        "word/footer3.xml",
    }

    with zipfile.ZipFile(template_path, "r") as zin:
        with zipfile.ZipFile(output_docx_path, "w", compression=zipfile.ZIP_DEFLATED) as zout:
            for item in zin.infolist():
                raw = zin.read(item.filename)
                if item.filename in target_xml_files:
                    raw = _process_xml_bytes(raw, data)
                zout.writestr(item, raw)

    return output_docx_path


def convert_docx_to_pdf(docx_path: Path, output_pdf_path: Optional[Path] = None) -> Path:
    """
    Convierte un archivo .docx a .pdf conservando toda la línea gráfica:
    - En Linux Debian (VM Proxmox): utiliza LibreOffice en modo headless (`soffice --headless --convert-to pdf`).
    - En Windows: intenta LibreOffice si está instalado o Microsoft Word vía COM automation.
    """
    docx_path = docx_path.resolve()
    if output_pdf_path is None:
        output_pdf_path = docx_path.with_suffix(".pdf")
    else:
        output_pdf_path = output_pdf_path.resolve()

    output_dir = output_pdf_path.parent
    output_dir.mkdir(parents=True, exist_ok=True)

    # 1. Buscar binario de LibreOffice (estándar en Debian Linux)
    soffice_candidates = [
        shutil.which("libreoffice"),
        shutil.which("soffice"),
        "/usr/bin/libreoffice",
        "/usr/bin/soffice",
        r"C:\Program Files\LibreOffice\program\soffice.exe",
    ]
    soffice_bin = next((c for c in soffice_candidates if c and os.path.exists(c)), None)

    if soffice_bin:
        # Usar perfil temporal aislado para permitir conversiones concurrentes en servidor web
        with tempfile.TemporaryDirectory(prefix="lo_profile_") as profile_dir:
            profile_uri = Path(profile_dir).as_uri()
            cmd = [
                soffice_bin,
                f"-env:UserInstallation={profile_uri}",
                "--headless",
                "--nologo",
                "--nofirststartwizard",
                "--convert-to",
                "pdf:writer_pdf_Export",
                "--outdir",
                str(output_dir),
                str(docx_path),
            ]
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=120)
            generated_pdf = output_dir / f"{docx_path.stem}.pdf"
            if proc.returncode == 0 and generated_pdf.exists():
                if generated_pdf != output_pdf_path:
                    shutil.move(str(generated_pdf), str(output_pdf_path))
                return output_pdf_path
            raise RuntimeError(
                f"Error convirtiendo a PDF con LibreOffice (code {proc.returncode}): {proc.stderr or proc.stdout}"
            )

    # 2. Fallback en Windows usando Microsoft Word COM Automation
    if platform.system().lower() == "windows":
        ps_script = f"""
        $ErrorActionPreference = 'Stop'
        $word = New-Object -ComObject Word.Application
        $word.Visible = $false
        $word.DisplayAlerts = 0
        try {{
            $doc = $word.Documents.Open('{str(docx_path)}')
            $doc.SaveAs([ref]'{str(output_pdf_path)}', [ref]17)
            $doc.Close([ref]$false)
        }} finally {{
            $word.Quit()
        }}
        """
        proc = subprocess.run(
            ["powershell", "-NoProfile", "-NonInteractive", "-Command", ps_script],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=120,
        )
        if proc.returncode == 0 and output_pdf_path.exists():
            return output_pdf_path
        raise RuntimeError(f"Error convirtiendo a PDF con Word COM: {proc.stderr or proc.stdout}")

    raise RuntimeError(
        "No se encontró LibreOffice para generar el PDF. "
        "En Debian ejecute: sudo apt-get install -y libreoffice-writer libreoffice-core fonts-liberation"
    )

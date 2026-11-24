const MESES_ES = [
  "ENERO", "FEBRERO", "MARZO", "ABRIL", "MAYO", "JUNIO",
  "JULIO", "AGOSTO", "SEPTIEMBRE", "OCTUBRE", "NOVIEMBRE", "DICIEMBRE"
];

// Catálogo de respaldo por si se abre el archivo HTML directamente sin servidor
const FALLBACK_CATALOG = {
  documents: [
    {
      id: "mop_upgrade_ha",
      name: "MOP - Upgrade BIG-IP F5 (Alta Disponibilidad HA)",
      category: "F5 BIG-IP / Networking",
      description: "Procedimiento operativo estándar (MOP) para actualización de software en clústeres BIG-IP F5 en configuración de Alta Disponibilidad (Active/Standby). Mantiene el diseño corporativo Hynet intacto.",
      template_file: "mop_upgrade_ha.docx",
      output_prefix: "MOP_UPGRADE_HA",
      active: true,
      fields: [
        { key: "CLIENTE", label: "Cliente", type: "text", placeholder: "Ej: EMPRESA DEMO S.A.", default: "", required: true, section: "Portada" },
        { key: "CASO", label: "Caso", type: "text", placeholder: "Ej: Upgrade F5", default: "Upgrade F5", required: true, section: "Portada" },
        { key: "ACTIVIDAD", label: "Actividad", type: "text", placeholder: "Ej: Actualización de equipos BIG-IP", default: "Actualización de equipos BIG-IP", required: true, section: "Portada" },
        { key: "FECHA", label: "Fecha", type: "date_custom", placeholder: "Ej: 27/OCTUBRE/2026", default: "27/OCTUBRE/2026", required: true, help: "Se completa con la fecha de hoy; haz clic para elegir otra en el calendario", section: "Portada" },
        { key: "VERSION_ACTUAL", label: "Versión actual", type: "text", placeholder: "Ej: X.Y.W", default: "", required: true, section: "Versiones" },
        { key: "VERSION", label: "Versión de destino", type: "text", placeholder: "Ej: X.Y.Z", default: "", required: true, section: "Versiones" },
        { key: "PROPOSITO", label: "Propósito", type: "textarea", placeholder: "", template: "El propósito de este MOP es hacer una actualización de la versión {VERSION_ACTUAL} a la versión {VERSION_DESTINO}.", default: "", required: true, section: "Introducción" },
        { key: "UBICACION", label: "Ubicación", type: "text", placeholder: "Ej: Las actividades serán realizadas en los equipos de forma remota.", default: "Las actividades serán realizadas en los equipos de forma remota.", required: true, section: "Introducción" },
        { key: "EQUIPOS_LISTA", label: "Equipos Requeridos (Clúster HA)", type: "list", min_items: 2, item_placeholder: "Nombre del equipo (Ej: EQUIPO-DEMO-01)", default: [], required: true, help: "Al ser Alta Disponibilidad (HA), se requieren como mínimo 2 equipos. Puedes agregar todos los nodos adicionales que necesites.", section: "1. Equipos y Recursos" }
      ]
    }
  ]
};

let catalogData = { documents: [] };
let currentDoc = null;
let listValuesState = {};
let tableValuesState = {};

document.addEventListener("DOMContentLoaded", async () => {
  await loadCatalog();

  document.getElementById("btnResetDefaults").addEventListener("click", () => {
    if (currentDoc) renderFormForDocument(currentDoc, true);
  });

  document.getElementById("docForm").addEventListener("submit", onGenerateSubmit);
});

async function loadCatalog() {
  try {
    const res = await fetch("/api/catalog");
    if (!res.ok) throw new Error("No disponible");
    catalogData = await res.json();
  } catch (e) {
    catalogData = FALLBACK_CATALOG;
  }

  renderCatalogCards();
}

function renderCatalogCards() {
  const grid = document.getElementById("catalogGrid");
  grid.innerHTML = "";
  renderBreadcrumb();

  const groups = GROUP_ORDER.map((name) => ({ name, docs: [] }));
  catalogData.documents.forEach((doc) => {
    const g = doc.group || "Otros";
    let entry = groups.find((x) => x.name === g);
    if (!entry) groups.push((entry = { name: g, docs: [] }));
    entry.docs.push(doc);
  });

  if (!currentGroup) {
    // Nivel 1: módulos (MOP | HLD | LLD | Ficha de proveedor | Handover)
    groups.forEach((group) => {
      const info = GROUP_INFO[group.name] || { label: group.name, desc: "" };
      const empty = group.docs.length === 0;
      const card = document.createElement("div");
      card.className = `doc-option-card group-card${empty ? " group-card-empty" : ""}`;
      card.innerHTML = `
        <div class="doc-option-top"><span class="doc-category-tag">${empty ? "Próximamente" : `${group.docs.length} modelo${group.docs.length === 1 ? "" : "s"}`}</span></div>
        <div class="doc-option-title">${escapeHtml(info.label)}</div>
        <div class="doc-option-desc">${escapeHtml(empty ? "" : info.desc)}</div>`;
      if (!empty) {
        card.addEventListener("click", () => {
          currentGroup = group.name;
          renderCatalogCards();
        });
      }
      grid.appendChild(card);
    });
    return;
  }

  // Nivel 2: modelos dentro del tipo elegido
  const group = groups.find((g) => g.name === currentGroup);
  (group ? group.docs : []).forEach((doc) => {
    const card = document.createElement("div");
    card.className = `doc-option-card ${currentDoc && currentDoc.id === doc.id ? "active" : ""}`;
    card.dataset.id = doc.id;
    card.innerHTML = `
      <div class="doc-option-top">
        <span class="doc-category-tag">${escapeHtml(doc.category || "Documento Técnico")}</span>
      </div>
      <div class="doc-option-title">${escapeHtml(doc.name)}</div>
      <div class="doc-option-desc">${escapeHtml(doc.description || "")}</div>
    `;
    card.addEventListener("click", () => selectDocument(doc.id));
    grid.appendChild(card);
  });
}

function renderBreadcrumb() {
  const nav = document.getElementById("breadcrumb");
  if (!nav) return;
  const crumbs = [{ label: "Tipo de documento", action: () => { currentGroup = null; clearSelection(); } }];
  if (currentGroup) {
    crumbs.push({ label: (GROUP_INFO[currentGroup] || { label: currentGroup }).label, action: () => clearSelection() });
  }
  if (currentDoc) crumbs.push({ label: currentDoc.name });

  nav.innerHTML = "";
  crumbs.forEach((c, i) => {
    const last = i === crumbs.length - 1;
    const el = document.createElement(last ? "span" : "button");
    el.className = last ? "crumb crumb-current" : "crumb";
    el.textContent = c.label;
    if (!last) {
      el.type = "button";
      el.addEventListener("click", () => { c.action(); renderCatalogCards(); });
    }
    nav.appendChild(el);
    if (!last) {
      const sep = document.createElement("span");
      sep.className = "crumb-sep";
      sep.textContent = "›";
      nav.appendChild(sep);
    }
  });
}

function clearSelection() {
  currentDoc = null;
  document.getElementById("workspaceArea").classList.add("hidden");
  document.getElementById("secCatalogo").scrollIntoView({ behavior: "smooth", block: "start" });
}

let currentGroup = null;
const GROUP_ORDER = ["MOP", "HLD", "LLD", "FichaProveedor", "Handover"];
const GROUP_INFO = {
  MOP: { label: "MOP", desc: "MOPs de actualización de software BIG-IP F5 (Standalone, Alta Disponibilidad HA)." },
  HLD: { label: "HLD", desc: "" },
  LLD: { label: "LLD", desc: "" },
  Handover: { label: "Handover", desc: "Traspaso de proyectos de Implementación a Soporte." },
  FichaProveedor: { label: "Ficha de proveedor", desc: "Documento interno con portales, soporte y métodos de contacto de cada fabricante / proveedor." }
};

function selectDocument(docId) {
  const found = catalogData.documents.find((d) => d.id === docId);
  if (!found) return;
  currentDoc = found;
  currentGroup = found.group || "Otros";
  renderCatalogCards();
  document.getElementById("workspaceArea").classList.remove("hidden");

  document.querySelectorAll(".doc-option-card").forEach((el) => {
    el.classList.toggle("active", el.dataset.id === docId);
  });

  document.getElementById("selectedDocTitle").textContent = found.name;
  document.getElementById("selectedDocDesc").textContent = found.description || "";
  document.getElementById("downloadPanel").classList.add("hidden");
  hideError();

  renderFormForDocument(found, true);
  document.getElementById("workspaceArea").scrollIntoView({ behavior: "smooth", block: "start" });
}

function isMopDoc(docDef) {
  return (docDef.group || "MOP") === "MOP";
}

function renderTableField(fieldKey) {
  const state = tableValuesState[fieldKey];
  const wrapper = document.getElementById(`table_wrapper_${fieldKey}`);
  if (!state || !wrapper) return;
  wrapper.innerHTML = "";

  state.rows.forEach((row, idx) => {
    const card = document.createElement("div");
    card.className = "table-row-card";

    const head = document.createElement("div");
    head.className = "table-row-head";
    const badge = document.createElement("span");
    badge.className = "equipo-badge";
    badge.textContent = state.numbered ? `Paso ${idx + 1}` : `Fila ${idx + 1}`;
    const delBtn = document.createElement("button");
    delBtn.type = "button";
    delBtn.className = "btn-danger-icon";
    delBtn.title = "Eliminar esta fila";
    delBtn.innerHTML = "&times;";
    delBtn.addEventListener("click", () => {
      state.rows.splice(idx, 1);
      renderTableField(fieldKey);
      updateLivePreview();
    });
    head.appendChild(badge);
    head.appendChild(delBtn);
    card.appendChild(head);

    const grid = document.createElement("div");
    grid.className = "table-row-grid";
    state.columns.forEach((col) => {
      const cell = document.createElement("div");
      const lbl = document.createElement("label");
      lbl.className = "table-cell-label";
      lbl.textContent = col.label;
      const input = document.createElement("input");
      input.type = "text";
      input.className = "form-control";
      input.placeholder = state.numbered
        ? `Describí el paso ${idx + 1}`
        : (row._hints && row._hints[col.key]) || col.label;
      input.value = row[col.key] || "";
      input.addEventListener("input", (e) => {
        row[col.key] = e.target.value;
        updateLivePreview();
      });
      cell.appendChild(lbl);
      cell.appendChild(input);
      grid.appendChild(cell);
    });
    card.appendChild(grid);
    wrapper.appendChild(card);
  });
}

function renderFormForDocument(docDef, useDefaults = true) {
  const container = document.getElementById("dynamicFormFields");
  container.innerHTML = "";
  listValuesState = {};
  tableValuesState = {};

  let currentSection = null;

  // Propósito automático en upgrades aunque el catálogo no traiga plantilla
  const hasVersions = docDef.fields.some((f) => f.key === "VERSION_ACTUAL");
  docDef.fields.forEach((f) => {
    if (f.key === "PROPOSITO" && hasVersions && !f.template) f.template = DEFAULT_PROPOSITO;
  });

  container.appendChild(buildVariablesGuide(docDef));

  docDef.fields.forEach((field) => {
    if (field.section && field.section !== currentSection) {
      currentSection = field.section;
      const secHeader = document.createElement("div");
      secHeader.className = "form-section-title";
      secHeader.textContent = currentSection;
      container.appendChild(secHeader);
    }

    const group = document.createElement("div");
    group.className = "form-group";
    if (field.show_if) group.dataset.showIf = field.show_if;

    const label = document.createElement("label");
    label.setAttribute("for", `field_${field.key}`);
    label.innerHTML = `${escapeHtml(field.label)} ${field.required ? '<span class="req-star">*</span>' : ""}`;
    group.appendChild(label);

    const initialVal = "";

    if (field.type === "textarea") {
      const textarea = document.createElement("textarea");
      textarea.className = "form-control";
      textarea.id = `field_${field.key}`;
      textarea.name = field.key;
      textarea.placeholder = field.placeholder || "";
      textarea.value = field.template || field.default || initialVal;
      textarea.addEventListener("input", updateLivePreview);
      group.appendChild(textarea);

      if (field.template) {
        const vars = [...new Set((field.template.match(/\{[A-Z_]+\}/g) || []))];
        const bar = document.createElement("div");
        bar.className = "field-help";
        bar.style.display = "flex";
        bar.style.flexWrap = "wrap";
        bar.style.gap = "6px";
        bar.style.alignItems = "center";
        const resetBtn = document.createElement("button");
        resetBtn.type = "button";
        resetBtn.className = "btn btn-secondary btn-sm";
        resetBtn.textContent = "Restaurar texto";
        resetBtn.addEventListener("click", () => {
          textarea.value = field.template;
          updateLivePreview();
        });
        bar.appendChild(resetBtn);
        group.appendChild(bar);
      }
    } else if (field.type === "date_custom") {
      // Solo selector de calendario; por defecto la fecha de hoy
      const datePicker = document.createElement("input");
      datePicker.type = "date";
      datePicker.className = "form-control date-only";
      datePicker.id = `field_${field.key}`;
      datePicker.name = field.key;
      datePicker.value = toIsoDate(new Date());
      datePicker.addEventListener("change", updateLivePreview);
      datePicker.addEventListener("click", () => datePicker.showPicker && datePicker.showPicker());
      group.appendChild(datePicker);
    } else if (field.type === "list") {
      const minItems = Number(field.min_items || 2);
      listValuesState[field.key] = {
        minItems,
        placeholder: field.item_placeholder || "Nombre del equipo",
        items: Array.from({ length: minItems }, () => "")
      };

      const listWrapper = document.createElement("div");
      listWrapper.id = `list_wrapper_${field.key}`;
      listWrapper.className = "equipos-list-container";
      group.appendChild(listWrapper);

      const addBtn = document.createElement("button");
      addBtn.type = "button";
      addBtn.className = "btn btn-secondary btn-sm";
      addBtn.textContent = "+ Agregar otro equipo al clúster";
      addBtn.addEventListener("click", () => {
        listValuesState[field.key].items.push("");
        renderDynamicListField(field.key);
        updateLivePreview();
      });
      group.appendChild(addBtn);
    } else if (field.type === "table") {
      tableValuesState[field.key] = {
        numbered: !!field.numbered,
        columns: field.columns || [],
        rows: (Array.isArray(field.default) ? field.default : []).map((r) => JSON.parse(JSON.stringify(r)))
      };
      const tblWrapper = document.createElement("div");
      tblWrapper.id = `table_wrapper_${field.key}`;
      group.appendChild(tblWrapper);

      const addRowBtn = document.createElement("button");
      addRowBtn.type = "button";
      addRowBtn.className = "btn btn-secondary btn-sm";
      addRowBtn.textContent = field.add_label || "+ Agregar fila";
      addRowBtn.addEventListener("click", () => {
        tableValuesState[field.key].rows.push({});
        renderTableField(field.key);
        updateLivePreview();
      });
      group.appendChild(addRowBtn);
    } else if (field.type === "checkbox") {
      label.remove();
      const row = document.createElement("label");
      row.className = "checkbox-row";
      const cb = document.createElement("input");
      cb.type = "checkbox";
      cb.id = `field_${field.key}`;
      cb.name = field.key;
      cb.checked = field.default === true;
      cb.addEventListener("change", () => { applyShowIf(); updateLivePreview(); });
      row.appendChild(cb);
      row.appendChild(document.createTextNode(field.label));
      group.appendChild(row);
    } else if (field.type === "select") {
      const select = document.createElement("select");
      select.className = "form-control";
      select.id = `field_${field.key}`;
      select.name = field.key;
      (field.options || []).forEach((opt) => {
        const o = document.createElement("option");
        o.value = opt;
        o.textContent = opt;
        select.appendChild(o);
      });
      select.value = initialVal || field.default || (field.options || [""])[0];
      select.addEventListener("change", () => { applyShowIf(); updateLivePreview(); });
      group.appendChild(select);
    } else {
      const input = document.createElement("input");
      input.type = "text";
      input.className = "form-control";
      input.id = `field_${field.key}`;
      input.name = field.key;
      input.placeholder = field.placeholder || "";
      input.value = (typeof field.default === "string" ? field.default : "") || initialVal;
      input.addEventListener("input", updateLivePreview);
      group.appendChild(input);
    }

    if (field.help) {
      const help = document.createElement("div");
      help.className = "field-help";
      help.textContent = field.help;
      group.appendChild(help);
    }

    container.appendChild(group);

    if (field.type === "list") {
      renderDynamicListField(field.key);
    }
    if (field.type === "table") {
      renderTableField(field.key);
    }
  });

  document.getElementById("previewMop").classList.toggle("hidden", !isMopDoc(docDef));
  document.getElementById("previewGeneric").classList.toggle("hidden", isMopDoc(docDef));
  applyShowIf();
  updateLivePreview();
}

// Muestra/oculta campos que dependen de una casilla (ej. versión de hotfix)
function applyShowIf() {
  document.querySelectorAll("#dynamicFormFields [data-show-if]").forEach((g) => {
    g.classList.toggle("hidden", !condMet(g.dataset.showIf));
  });
}

// Condición "CAMPO" (casilla marcada) o "CAMPO=valor" (select con ese valor)
function condMet(cond) {
  if (!cond) return false;
  const neg = cond.includes("!=");
  const [key, val] = cond.split(neg ? "!=" : "=");
  const el = document.getElementById(`field_${key}`);
  if (!el) return false;
  if (val !== undefined) return neg ? el.value !== val : el.value === val;
  return el.type === "checkbox" ? el.checked : !!el.value;
}

function renderDynamicListField(fieldKey) {
  const state = listValuesState[fieldKey];
  const wrapper = document.getElementById(`list_wrapper_${fieldKey}`);
  if (!state || !wrapper) return;

  wrapper.innerHTML = "";
  const canDelete = state.items.length > state.minItems;

  state.items.forEach((val, idx) => {
    const row = document.createElement("div");
    row.className = "equipo-row";

    const badge = document.createElement("span");
    badge.className = "equipo-badge";
    badge.textContent = `Equipo ${idx + 1}`;

    const input = document.createElement("input");
    input.type = "text";
    input.className = "form-control";
    input.placeholder = `${state.placeholder} (Nodo ${idx + 1})`;
    input.value = val;
    input.addEventListener("input", (e) => {
      state.items[idx] = e.target.value;
      updateLivePreview();
    });

    const delBtn = document.createElement("button");
    delBtn.type = "button";
    delBtn.className = "btn-danger-icon";
    delBtn.title = canDelete
      ? "Eliminar este equipo"
      : `Mínimo requerido: ${state.minItems} equipos (Alta Disponibilidad)`;
    delBtn.disabled = !canDelete;
    delBtn.innerHTML = "&times;";
    delBtn.addEventListener("click", () => {
      if (state.items.length > state.minItems) {
        state.items.splice(idx, 1);
        renderDynamicListField(fieldKey);
        updateLivePreview();
      }
    });

    row.appendChild(badge);
    row.appendChild(input);
    row.appendChild(delBtn);
    wrapper.appendChild(row);
  });
}

function collectFormData() {
  const data = {};
  if (!currentDoc) return data;

  currentDoc.fields.forEach((field) => {
    if (field.type === "table") {
      const state = tableValuesState[field.key];
      data[field.key] = state
        ? state.rows.map((r) => {
            const out = {};
            state.columns.forEach((c) => { out[c.key] = (r[c.key] || "").trim(); });
            return out;
          })
        : [];
    } else if (field.type === "list") {
      const state = listValuesState[field.key];
      data[field.key] = state ? state.items.map((x) => x.trim()).filter(Boolean) : [];
    } else if (field.type === "checkbox") {
      const el = document.getElementById(`field_${field.key}`);
      data[field.key] = el && el.checked ? "SI" : "";
    } else if (field.type === "date_custom") {
      const el = document.getElementById(`field_${field.key}`);
      data[field.key] = el && el.value ? formatDateSpanish(isoToDate(el.value)) : "";
    } else {
      const el = document.getElementById(`field_${field.key}`);
      data[field.key] = el ? el.value.trim() : "";
    }
  });

  // Resolver variables {CLAVE} en todos los campos de texto (con los valores sin resolver)
  const raw = { ...data };
  currentDoc.fields.forEach((field) => {
    if (typeof raw[field.key] === "string" && field.type !== "date_custom") {
      data[field.key] = resolveTemplateVars(raw[field.key], raw, field.key);
    } else if (field.type === "table") {
      data[field.key] = raw[field.key].map((row) => {
        const out = {};
        Object.keys(row).forEach((k) => { out[k] = resolveTemplateVars(row[k], raw, field.key); });
        return out;
      });
    }
  });

  return data;
}

const VAR_ALIASES = { VERSION_DESTINO: "VERSION" };
const DEFAULT_PROPOSITO = "El propósito de este MOP es hacer una actualización de la versión {VERSION_ACTUAL} a la versión {VERSION_DESTINO}.";
let lastFocusedField = null;

// Si la variable no existe en el formulario, se deja tal cual como texto
function resolveTemplateVars(text, data, selfKey, emptyMark = "______") {
  return text.replace(/\{\s*([A-Za-z_]+)\s*\}/g, (match, name) => {
    const key = VAR_ALIASES[name.toUpperCase()] || name.toUpperCase();
    if (!(key in data) || key === selfKey) return match;
    const val = data[key];
    if (Array.isArray(val)) return val.length ? val.join(", ") : emptyMark;
    return val ? String(val) : emptyMark;
  });
}

function buildVariablesGuide(docDef) {
  const box = document.createElement("div");
  box.className = "field-help";
  box.style.cssText = "border:1px solid rgba(120,170,255,.35);background:rgba(60,120,220,.08);border-radius:10px;padding:12px 14px;margin-bottom:18px;line-height:1.5";
  box.innerHTML = `<strong>ℹ️ Variables con { }</strong><br>
    En cualquier campo de texto puedes escribir <code>{NOMBRE_VARIABLE}</code> y se reemplazará en vivo por el valor de ese campo del formulario.
    Si la variable no existe, se deja como texto. Haz clic en una variable para insertarla en el último campo que editaste.`;
  const chips = document.createElement("div");
  chips.style.cssText = "display:flex;flex-wrap:wrap;gap:6px;margin-top:8px";
  const vars = docDef.fields.filter((f) => f.type !== "table").map((f) => ({ name: f.key, label: f.label }));
  if (docDef.fields.some((f) => f.key === "VERSION")) vars.push({ name: "VERSION_DESTINO", label: "Versión de destino (alias)" });
  vars.forEach(({ name, label }) => {
    const chip = document.createElement("button");
    chip.type = "button";
    chip.className = "btn btn-secondary btn-sm";
    chip.title = label;
    chip.textContent = `{${name}}`;
    chip.addEventListener("mousedown", (e) => e.preventDefault());
    chip.addEventListener("click", () => {
      const el = lastFocusedField;
      if (!el || !document.body.contains(el)) return;
      const s = el.selectionStart ?? el.value.length;
      const e2 = el.selectionEnd ?? s;
      el.setRangeText(`{${name}}`, s, e2, "end");
      el.focus();
      updateLivePreview();
    });
    chips.appendChild(chip);
  });
  box.appendChild(chips);
  return box;
}

document.addEventListener("focusin", (e) => {
  const t = e.target;
  if (t && t.closest && t.closest("#dynamicFormFields") && (t.tagName === "TEXTAREA" || (t.tagName === "INPUT" && t.type === "text"))) {
    lastFocusedField = t;
  }
});


function updateLivePreview() {
  const data = collectFormData();

  if (currentDoc && !isMopDoc(currentDoc)) {
    renderGenericPreview(currentDoc, data);
    return;
  }

  setPreviewText("prev_CLIENTE", data.CLIENTE || "______");
  setPreviewText("prev_CASO", data.CASO || "______");
  setPreviewText("prev_ACTIVIDAD", data.ACTIVIDAD || "______");
  setPreviewText("prev_FECHA", data.FECHA || "______");
  setPreviewText("prev_PROPOSITO", data.PROPOSITO || "______");
  setPreviewText("prev_UBICACION", data.UBICACION || "______");
  setPreviewText("prev_VERSION", data.VERSION || "______");

  const ulEquipos = document.getElementById("prev_EQUIPOS_LISTA");
  if (ulEquipos) {
    ulEquipos.innerHTML = "";
    const items = Array.isArray(data.EQUIPOS_LISTA) && data.EQUIPOS_LISTA.length > 0
      ? data.EQUIPOS_LISTA
      : ["______", "______"];
    items.forEach((eq) => {
      const li = document.createElement("li");
      li.textContent = eq;
      ulEquipos.appendChild(li);
    });
  }
}

function setPreviewText(id, text) {
  const el = document.getElementById(id);
  if (el) el.textContent = text;
}

// Vista previa genérica (Handover y otros documentos no-MOP) construida desde el catálogo
function renderGenericPreview(docDef, data) {
  const box = document.getElementById("previewGeneric");
  if (!box) return;
  const labelCols = {};
  let html = `<div class="doc-preview-page"><h4 class="doc-h1">${escapeHtml(docDef.name)}</h4>`;
  let section = null;
  let pairs = [];
  const flushPairs = () => {
    if (!pairs.length) return;
    html += `<table class="prev-table">${pairs.map(([l, v]) => `<tr><th>${escapeHtml(l)}</th><td>${escapeHtml(v)}</td></tr>`).join("")}</table>`;
    pairs = [];
  };
  docDef.fields.forEach((f) => {
    if (f.section !== section) {
      flushPairs();
      section = f.section;
      html += `<h5 class="doc-h2">${escapeHtml(section || "")}</h5>`;
    }
    if (f.type === "table") {
      flushPairs();
      const cols = f.columns || [];
      const lk = cols.filter((c) => c.label_col).map((c) => c.key);
      const dk = cols.filter((c) => !c.label_col).map((c) => c.key);
      let rows = (data[f.key] || []).filter((r) => (dk.length ? dk : cols.map((c) => c.key)).some((k) => r[k]));
      if (!rows.length) rows = [{}];
      html += `<div class="prev-sub">${escapeHtml(f.label)}</div><table class="prev-table prev-grid"><tr>${cols.map((c) => `<th>${escapeHtml(c.label)}</th>`).join("")}</tr>`;
      rows.forEach((r) => {
        html += `<tr>${cols.map((c) => `<td>${escapeHtml(r[c.key] || "-")}</td>`).join("")}</tr>`;
      });
      html += "</table>";
      labelCols[f.key] = lk;
    } else {
      const v = data[f.key] || f.empty_value || "______";
      pairs.push([f.label, v]);
    }
  });
  flushPairs();
  html += `<div class="page-note">El diseño, encabezados y textos fijos del documento original se mantienen intactos.</div></div>`;
  box.innerHTML = html;
}

async function onGenerateSubmit(e) {
  e.preventDefault();
  hideError();

  if (!currentDoc) return;
  const data = collectFormData();

  // Validaciones en el cliente
  for (const field of currentDoc.fields) {
    if (field.show_if && !condMet(field.show_if)) continue; // campo oculto: no se valida
    if (field.type === "list") {
      const minItems = Number(field.min_items || 2);
      const validItems = data[field.key] || [];
      if (validItems.length < minItems) {
        showError(`El campo "${field.label}" requiere al menos ${minItems} equipos con nombre completo.`);
        return;
      }
    } else if (field.required && !data[field.key]) {
      showError(`Por favor complete el campo obligatorio: "${field.label}".`);
      return;
    } else if (field.required_if && condMet(field.required_if) && !data[field.key]) {
      showError(`Por favor complete el campo: "${field.label}".`);
      return;
    }
  }

  const btn = document.getElementById("btnGenerate");
  const originalText = btn.textContent;
  btn.disabled = true;
  btn.textContent = "Generando Word y PDF...";

  try {
    const res = await fetch("/api/generate", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        doc_id: currentDoc.id,
        data: data,
        generate_pdf: true
      })
    });

    const result = await res.json();
    if (!res.ok) {
      throw new Error(result.detail || "Error al generar los documentos.");
    }

    const panel = document.getElementById("downloadPanel");
    panel.classList.remove("hidden");

    document.getElementById("generatedDocName").textContent = result.friendly_name;

    const btnWord = document.getElementById("btnDownloadDocx");
    btnWord.href = `${result.docx_url}?download_as=${encodeURIComponent(result.docx_filename)}`;
    btnWord.setAttribute("download", result.docx_filename);

    const btnPdf = document.getElementById("btnDownloadPdf");
    const pdfWarn = document.getElementById("pdfWarningMsg");

    if (result.pdf_ready && result.pdf_url) {
      btnPdf.href = `${result.pdf_url}?download_as=${encodeURIComponent(result.pdf_filename)}`;
      btnPdf.setAttribute("download", result.pdf_filename);
      btnPdf.classList.remove("disabled");
      pdfWarn.classList.add("hidden");
    } else {
      btnPdf.href = "#";
      btnPdf.classList.add("disabled");
      pdfWarn.textContent = result.pdf_error
        ? `Nota PDF: ${result.pdf_error}`
        : "El archivo Word (.docx) está listo. La conversión a PDF requiere LibreOffice en el servidor.";
      pdfWarn.classList.remove("hidden");
    }

    // Documentos adicionales (ej. HA "1 equipo por ventana" -> MOP Ventana 2)
    const extra = document.getElementById("extraDownloads");
    const others = (result.files || []).slice(1);
    extra.innerHTML = "";
    extra.classList.toggle("hidden", others.length === 0);
    others.forEach((f) => {
      const item = document.createElement("div");
      item.className = "extra-item";
      const pdf = f.pdf_ready && f.pdf_url
        ? `<a class="btn btn-pdf" href="${f.pdf_url}?download_as=${encodeURIComponent(f.pdf_filename)}" download="${escapeHtml(f.pdf_filename)}">Descargar PDF (.pdf)</a>`
        : "";
      item.innerHTML = `<div class="extra-name">${escapeHtml(f.friendly_name)}</div>
        <a class="btn btn-word" href="${f.docx_url}?download_as=${encodeURIComponent(f.docx_filename)}" download="${escapeHtml(f.docx_filename)}">Descargar Word (.docx)</a>${pdf}`;
      extra.appendChild(item);
    });

    panel.scrollIntoView({ behavior: "smooth", block: "nearest" });
  } catch (err) {
    showError(err instanceof TypeError ? "No se pudo conectar con el servidor. Verifique su conexión (VPN/red) y que el servicio esté activo en la VM." : (err.message || "Error al generar el documento."));
  } finally {
    btn.disabled = false;
    btn.textContent = originalText;
  }
}

function toIsoDate(d) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}

function isoToDate(iso) {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(y, m - 1, d);
}

function formatDateSpanish(dateObj) {
  const day = String(dateObj.getDate()).padStart(2, "0");
  const month = MESES_ES[dateObj.getMonth()];
  const year = dateObj.getFullYear();
  return `${day}/${month}/${year}`;
}

function showError(msg) {
  const box = document.getElementById("formErrorBox");
  box.textContent = msg;
  box.classList.remove("hidden");
}

function hideError() {
  const box = document.getElementById("formErrorBox");
  box.textContent = "";
  box.classList.add("hidden");
}

function escapeHtml(str) {
  return String(str)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

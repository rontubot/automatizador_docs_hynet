// Historial de documentos del usuario (panel lateral desde el menú del avatar)
(() => {
  const drawer = document.getElementById("historyDrawer");
  const backdrop = document.getElementById("historyBackdrop");
  const list = document.getElementById("historyList");
  const search = document.getElementById("historySearch");
  let items = [];
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  function open() {
    document.getElementById("userDropdown")?.classList.add("hidden");
    drawer.classList.add("open");
    backdrop.classList.remove("hidden");
    drawer.setAttribute("aria-hidden", "false");
    search.value = "";
    load();
  }
  function close() {
    drawer.classList.remove("open");
    backdrop.classList.add("hidden");
    drawer.setAttribute("aria-hidden", "true");
  }

  async function load() {
    list.innerHTML = `<div class="history-empty">Cargando...</div>`;
    try {
      const res = await fetch("/api/history");
      items = res.ok ? await res.json() : [];
    } catch { items = []; }
    render();
  }

  function render() {
    const q = search.value.trim().toLowerCase();
    const shown = items.filter((h) => !q || `${h.title} ${h.doc_name}`.toLowerCase().includes(q));
    if (!shown.length) {
      list.innerHTML = `<div class="history-empty">${items.length ? "Sin resultados." : "Aún no generó documentos."}</div>`;
      return;
    }
    list.innerHTML = shown.map((h, i) => {
      const d = new Date(h.created_at);
      const f = h.files[0] || {};
      const extra = h.files.length > 1 ? ` <span class="role-pill">${h.files.length} archivos</span>` : "";
      return `
      <div class="history-item" style="--i:${i}">
        <div class="hi-top">
          <span class="doc-category-tag">${esc(h.doc_name)}</span>
          <span class="hi-date">${d.toLocaleDateString("es-AR")} ${d.toLocaleTimeString("es-AR", { hour: "2-digit", minute: "2-digit" })}</span>
        </div>
        <div class="hi-title">${esc(h.title)}${extra}</div>
        <div class="hi-actions">
          <button type="button" class="btn btn-primary btn-sm" data-use="${h.id}">Usar estos datos</button>
          ${f.docx_url ? `<a class="btn btn-secondary btn-sm" href="${f.docx_url}?download_as=${encodeURIComponent(f.docx_filename || "")}">Word</a>` : ""}
          ${f.pdf_url ? `<a class="btn btn-secondary btn-sm" href="${f.pdf_url}?download_as=${encodeURIComponent(f.pdf_filename || "")}">PDF</a>` : ""}
          <button type="button" class="btn-danger-icon" title="Eliminar del historial" data-del="${h.id}">&times;</button>
        </div>
      </div>`;
    }).join("");
  }

  list.addEventListener("click", async (e) => {
    const use = e.target.closest("[data-use]");
    const del = e.target.closest("[data-del]");
    if (use) {
      use.disabled = true;
      const res = await fetch(`/api/history/${use.dataset.use}`);
      if (!res.ok) return (use.disabled = false);
      const h = await res.json();
      if (window.loadFromHistory && window.loadFromHistory(h.doc_id, h.form_state)) {
        close();
      } else {
        use.disabled = false;
        alert("Este modelo de documento ya no está disponible en el catálogo.");
      }
    } else if (del) {
      await fetch(`/api/history/${del.dataset.del}`, { method: "DELETE" });
      items = items.filter((h) => String(h.id) !== del.dataset.del);
      render();
    }
  });

  document.getElementById("btnHistory")?.addEventListener("click", open);
  document.getElementById("historyClose").addEventListener("click", close);
  backdrop.addEventListener("click", close);
  search.addEventListener("input", render);
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && drawer.classList.contains("open")) close(); });
})();

const msg = document.getElementById("adminMsg");
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

function showMsg(text, ok) {
  msg.textContent = text;
  msg.className = `alert ${ok ? "alert-success" : "alert-error"}`;
}

async function api(url, method = "GET", body) {
  const res = await fetch(url, {
    method,
    headers: body ? { "Content-Type": "application/json" } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.detail || "Error");
  return data;
}

async function loadUsers() {
  const users = await api("/api/auth/users");
  document.getElementById("usersBody").innerHTML = users.map((u) => `
    <tr class="${u.active ? "" : "row-disabled"}">
      <td><b>${esc(u.username)}</b></td>
      <td>${esc(u.full_name)}</td>
      <td><span class="role-pill ${u.role}">${u.role === "admin" ? "Admin" : "Usuario"}</span></td>
      <td>${u.active ? "Activo" : "Inactivo"}</td>
      <td>${new Date(u.created_at).toLocaleDateString("es-AR")}</td>
      <td class="actions">
        <button class="btn btn-secondary btn-sm" data-act="toggle" data-id="${u.id}" data-active="${u.active}">${u.active ? "Desactivar" : "Activar"}</button>
        <button class="btn btn-secondary btn-sm" data-act="pass" data-id="${u.id}" data-name="${esc(u.username)}">Cambiar clave</button>
      </td>
    </tr>`).join("");
}

document.getElementById("usersBody").addEventListener("click", async (e) => {
  const b = e.target.closest("button[data-act]");
  if (!b) return;
  try {
    if (b.dataset.act === "toggle") {
      await api(`/api/auth/users/${b.dataset.id}`, "PATCH", { active: b.dataset.active !== "1" });
      showMsg("Estado actualizado.", true);
    } else {
      openPwModal(b.dataset.id, b.dataset.name);
      return;
    }
    loadUsers();
  } catch (ex) { showMsg(ex.message, false); }
});

document.getElementById("newUserForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  try {
    await api("/api/auth/users", "POST", {
      username: nuUser.value, full_name: nuName.value, password: nuPass.value, role: nuRole.value,
    });
    showMsg(`Usuario '${nuUser.value}' creado.`, true);
    e.target.reset();
    loadUsers();
  } catch (ex) { showMsg(ex.message, false); }
});

loadUsers();

// ---------- Modal de cambio de contraseña ----------
const pwModal = document.getElementById("pwModal");
const pwErr = document.getElementById("pwError");
let pwUserId = null;

function openPwModal(id, name) {
  pwUserId = id;
  document.getElementById("pwUserName").textContent = name;
  document.getElementById("pwForm").reset();
  pwErr.classList.add("hidden");
  pwModal.classList.remove("hidden");
  setTimeout(() => document.getElementById("pwNew").focus(), 50);
}
function closePwModal() { pwModal.classList.add("hidden"); pwUserId = null; }

document.getElementById("pwCancel").addEventListener("click", closePwModal);
pwModal.addEventListener("click", (e) => { if (e.target === pwModal) closePwModal(); });
document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !pwModal.classList.contains("hidden")) closePwModal(); });

document.getElementById("pwForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const p1 = document.getElementById("pwNew").value;
  const p2 = document.getElementById("pwConfirm").value;
  const fail = (m) => { pwErr.textContent = m; pwErr.classList.remove("hidden"); };
  if (p1.length < 8) return fail("La contraseña debe tener al menos 8 caracteres.");
  if (p1 !== p2) return fail("Las contraseñas no coinciden.");
  const btn = document.getElementById("pwSave");
  btn.disabled = true;
  try {
    await api(`/api/auth/users/${pwUserId}`, "PATCH", { password: p1 });
    closePwModal();
    showMsg("Contraseña actualizada (se cerraron sus sesiones abiertas).", true);
  } catch (ex) { fail(ex.message); }
  finally { btn.disabled = false; }
});

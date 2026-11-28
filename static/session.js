// Si el navegador restaura la página desde su caché de "Atrás/Adelante", revalidar con el servidor
window.addEventListener("pageshow", (e) => { if (e.persisted) window.location.reload(); });

// Datos de sesión en la topbar + cierre de sesión (compartido por index y admin)
(async () => {
  const res = await fetch("/api/auth/me");
  if (res.status === 401) return (window.location.href = "/login.html");
  const me = await res.json();
  window.currentUser = me;
  const av = document.getElementById("userAvatar");
  if (av) {
    const name = me.full_name || me.username;
    av.textContent = name.split(/\s+/).map((p) => p[0]).join("").slice(0, 2).toUpperCase();
    av.title = name;
    document.getElementById("udName").textContent = name;
    document.getElementById("udRole").textContent = me.role === "admin" ? "Administrador" : "Usuario";
  }
  const adminLink = document.getElementById("adminLink");
  if (adminLink && me.role === "admin") adminLink.classList.remove("hidden");
  document.dispatchEvent(new CustomEvent("session-ready", { detail: me }));
})();

document.getElementById("btnLogout")?.addEventListener("click", async () => {
  await fetch("/api/auth/logout", { method: "POST" });
  window.location.href = "/login.html";
});

// Si la sesión expira mientras se usa la app, redirigir al login
const _fetch = window.fetch;
window.fetch = async (...args) => {
  const r = await _fetch(...args);
  if (r.status === 401 && !String(args[0]).includes("/api/auth/login")) window.location.href = "/login.html";
  return r;
};

// Menú desplegable del avatar
document.getElementById("userAvatar")?.addEventListener("click", (e) => {
  e.stopPropagation();
  document.getElementById("userDropdown").classList.toggle("hidden");
});
document.addEventListener("click", (e) => {
  const dd = document.getElementById("userDropdown");
  if (dd && !dd.contains(e.target)) dd.classList.add("hidden");
});

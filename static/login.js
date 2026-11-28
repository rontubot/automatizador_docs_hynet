document.getElementById("loginForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const err = document.getElementById("loginError");
  const btn = document.getElementById("btnLogin");
  err.classList.add("hidden");
  btn.disabled = true;
  btn.textContent = "Ingresando...";
  try {
    const res = await fetch("/api/auth/login", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        username: document.getElementById("username").value,
        password: document.getElementById("password").value,
      }),
    });
    if (!res.ok) throw new Error((await res.json()).detail || "Error al iniciar sesión.");
    window.location.href = "/";
  } catch (ex) {
    err.textContent = ex.message;
    err.classList.remove("hidden");
  } finally {
    btn.disabled = false;
    btn.textContent = "Ingresar";
  }
});

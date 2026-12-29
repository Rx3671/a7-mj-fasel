const base = "/mj-fasel/admin";
const get = (id) => document.getElementById(id);
const message = get("message");
let csrfToken = "";
let listedCodes = [];
let selectedCodes = new Set();

async function api(path, options = {}) {
  const method = options.method || "GET";
  const headers = { ...(options.body ? { "Content-Type": "application/json" } : {}) };
  if (!["GET", "HEAD", "OPTIONS"].includes(method)) headers["X-CSRF-Token"] = csrfToken;
  const response = await fetch(base + path, {
    ...options, method, headers, credentials: "same-origin", cache: "no-store", redirect: "error",
  });
  if (response.status === 401) throw new Error("انتهت الجلسة أو يلزم تسجيل الدخول.");
  if (response.status === 403) throw new Error("تعذّر التحقق من الطلب الآمن.");
  if (!response.ok) throw new Error("تعذّر تنفيذ الطلب.");
  return response.status === 204 ? null : response.json();
}

async function action(control, task) {
  control.disabled = true;
  message.textContent = "";
  try {
    await task();
  } catch (error) {
    message.textContent = error.message;
  } finally {
    control.disabled = false;
  }
}

function cell(row, value, direction) {
  const target = row.insertCell();
  target.textContent = value;
  if (direction) target.dir = direction;
  return target;
}

async function loadSubscribers() {
  const body = get("rows");
  const people = await api("/subscribers");
  body.replaceChildren();
  for (const person of people.subscribers) {
    const row = body.insertRow();
    cell(row, person.email, "ltr");
    cell(row, person.code || "—", "ltr");
    cell(row, new Date(person.expiresAt).toLocaleString("ar-SA", {
      calendar: "gregory", timeZone: "Asia/Riyadh",
    }));
    cell(row, String(Math.max(0, Math.ceil(
      (Date.parse(person.expiresAt) - Date.parse(people.serverTime)) / 86400000,
    ))));
    cell(row, person.deviceName ? `${person.deviceName} · ${person.platform || ""}` : "—");
    cell(row, `${person.deviceCount || 0} / 3`);
    cell(row, person.streamActive ? "نشط" : "متوقف");
    const controls = row.insertCell();
    for (const [label, run] of [
      ["تجديد شهر", async () => {
        if (!confirm(`تجديد اشتراك ${person.email} لشهر واحد؟`)) return;
        await api(`/subscribers/${encodeURIComponent(person.uid)}/renew`, { method: "POST" });
        await loadSubscribers();
      }],
      ["حذف", async () => {
        if (!confirm(`حذف اشتراك ${person.email} وإيقاف وصوله؟`)) return;
        await api(`/subscribers/${encodeURIComponent(person.uid)}`, { method: "DELETE" });
        await loadSubscribers();
      }],
    ]) {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = label;
      button.addEventListener("click", () => action(button, run));
      controls.append(button);
    }
  }
}

function updateCodeSelection() {
  const selectedCount = selectedCodes.size;
  get("selection-count").textContent = `${selectedCount} محدد`;
  get("copy-selected").disabled = selectedCount === 0;
  get("delete-selected").disabled = selectedCount === 0;
  const selectAll = get("select-all-codes");
  selectAll.checked = listedCodes.length > 0 && selectedCount === listedCodes.length;
  selectAll.indeterminate = selectedCount > 0 && selectedCount < listedCodes.length;
  for (const checkbox of get("code-list").querySelectorAll(".code-select")) {
    checkbox.checked = selectedCodes.has(checkbox.dataset.code);
  }
}

async function loadCodes(options) {
  const codes = await api("/codes", options);
  listedCodes = codes.map((entry) => entry.code);
  selectedCodes = new Set([...selectedCodes].filter((code) => listedCodes.includes(code)));
  get("code-list").replaceChildren(...codes.map((entry) => {
    const row = document.createElement("li");
    row.className = "code-row";
    const checkbox = document.createElement("input");
    checkbox.className = "code-select";
    checkbox.type = "checkbox";
    checkbox.dataset.code = entry.code;
    checkbox.setAttribute("aria-label", `تحديد الكود ${entry.code}`);
    checkbox.addEventListener("change", () => {
      if (checkbox.checked) selectedCodes.add(entry.code);
      else selectedCodes.delete(entry.code);
      updateCodeSelection();
    });
    const code = document.createElement("code");
    code.textContent = entry.code;
    const kind = document.createElement("span");
    kind.className = "code-kind";
    kind.textContent = (
      entry.code.startsWith("MJTV-TRAIL-") || entry.code.startsWith("MJ-TRAIL-")
    ) ? "تجريبي · 3 أيام" : "اشتراك · 30 يومًا";
    row.append(checkbox, code, kind);
    return row;
  }));
  updateCodeSelection();
}

function showTab(tab) {
  get("subscribers").hidden = tab !== "subscribers";
  get("codes").hidden = tab !== "codes";
  get("settings").hidden = tab !== "settings";
  get("sub-tab").setAttribute("aria-pressed", String(tab === "subscribers"));
  get("code-tab").setAttribute("aria-pressed", String(tab === "codes"));
  get("settings-tab").setAttribute("aria-pressed", String(tab === "settings"));
}

async function loadSettings() {
  const response = await fetch("/mj-fasel/settings", { cache: "no-store" });
  if (!response.ok) throw new Error("تعذّر تحميل إعدادات التطبيق.");
  const values = await response.json();
  get("local-mode").checked = values.localMode === true;
  get("account-sync-enabled").checked = values.accountSyncEnabled !== false;
  get("local-mode-message").value = values.localModeMessage || "";
  get("user-message").value = values.userMessage || "";
}

get("sub-tab").addEventListener("click", () => action(get("sub-tab"), async () => {
  showTab("subscribers");
  await loadSubscribers();
}));
get("code-tab").addEventListener("click", () => action(get("code-tab"), async () => {
  showTab("codes");
  await loadCodes();
}));
get("settings-tab").addEventListener("click", () => action(get("settings-tab"), async () => {
  showTab("settings");
  await loadSettings();
}));
get("settings-form").addEventListener("submit", (event) => {
  event.preventDefault();
  action(event.submitter, async () => {
    await api("/settings", {
      method: "POST",
      body: JSON.stringify({
        localMode: get("local-mode").checked,
        accountSyncEnabled: get("account-sync-enabled").checked,
        localModeMessage: get("local-mode-message").value,
        userMessage: get("user-message").value,
      }),
    });
    message.textContent = "تم حفظ إعدادات التطبيق.";
  });
});
get("generate").addEventListener("submit", (event) => {
  event.preventDefault();
  const count = Number(get("count").value);
  const type = event.submitter?.id === "generate-trials" ? "trial" : "standard";
  action(event.submitter, () => loadCodes({
    method: "POST", body: JSON.stringify({ count, type }),
  }));
});
get("select-all-codes").addEventListener("change", (event) => {
  selectedCodes = event.currentTarget.checked ? new Set(listedCodes) : new Set();
  updateCodeSelection();
});
get("copy-selected").addEventListener("click", () => action(get("copy-selected"), async () => {
  const codes = listedCodes.filter((code) => selectedCodes.has(code));
  if (!codes.length) return;
  await navigator.clipboard.writeText(codes.join("\n"));
  message.textContent = `نُسخ ${codes.length} كودًا محددًا.`;
}));
get("delete-selected").addEventListener("click", () => action(get("delete-selected"), async () => {
  const codes = listedCodes.filter((code) => selectedCodes.has(code));
  if (!codes.length || !confirm(`حذف ${codes.length} كودًا غير مستخدم؟`)) return;
  let deleted = 0;
  for (let index = 0; index < codes.length; index += 50) {
    const result = await api("/codes", {
      method: "DELETE", body: JSON.stringify({ codes: codes.slice(index, index + 50) }),
    });
    deleted += result.deleted;
  }
  selectedCodes.clear();
  await loadCodes();
  message.textContent = `حُذف ${deleted} كودًا غير مستخدم.`;
}));
get("copy").addEventListener("click", () => action(get("copy"), async () => {
  if (!listedCodes.length) return;
  await navigator.clipboard.writeText(listedCodes.join("\n"));
  message.textContent = `نُسخ ${listedCodes.length} كودًا.`;
}));

async function showAdmin() {
  get("login-form").hidden = true;
  get("admin").hidden = false;
  get("logout").hidden = false;
  await loadSubscribers();
  showTab("subscribers");
}

get("login-form").addEventListener("submit", (event) => {
  event.preventDefault();
  const button = event.submitter;
  action(button, async () => {
    const response = await fetch(`${base}/login`, {
      method: "POST", credentials: "same-origin", cache: "no-store",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ username: get("username").value, password: get("password").value }),
    });
    if (!response.ok) throw new Error("اسم المستخدم أو كلمة المرور غير صحيحة، أو تعذّر تسجيل الدخول.");
    const result = await response.json();
    csrfToken = result.csrfToken;
    get("password").value = "";
    await showAdmin();
  });
});
get("logout").addEventListener("click", () => action(get("logout"), async () => {
  await api("/logout", { method: "POST" });
  csrfToken = "";
  get("admin").hidden = true;
  get("login-form").hidden = false;
  get("logout").hidden = true;
  get("rows").replaceChildren();
  get("code-list").replaceChildren();
  listedCodes = [];
  selectedCodes.clear();
  updateCodeSelection();
}));

try {
  const response = await fetch(`${base}/session`, {
    credentials: "same-origin", cache: "no-store", redirect: "error",
  });
  if (response.ok) {
    csrfToken = (await response.json()).csrfToken;
    await showAdmin();
  }
} catch (error) {
  message.textContent = error.message;
}

import { initializeApp } from "https://www.gstatic.com/firebasejs/11.10.0/firebase-app.js";
import {
  GoogleAuthProvider, getAuth, inMemoryPersistence, onAuthStateChanged,
  setPersistence, signInWithPopup, signOut,
} from "https://www.gstatic.com/firebasejs/11.10.0/firebase-auth.js";

const base = "/mj-fasel/admin";
const get = (id) => document.getElementById(id);
const message = get("message");
let identity;
let listedCodes = [];

async function api(path, options = {}) {
  if (!identity?.currentUser) throw new Error("سجّل الدخول أولًا.");
  const token = await identity.currentUser.getIdToken();
  const response = await fetch(base + path, {
    ...options,
    headers: {
      Authorization: `Bearer ${token}`,
      ...(options.body ? { "Content-Type": "application/json" } : {}),
    },
    cache: "no-store",
    redirect: "error",
  });
  if (response.status === 403) throw new Error("الحساب لا يملك صلاحية إدارة الاشتراكات.");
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

async function loadCodes(options) {
  const codes = await api("/codes", options);
  listedCodes = codes.map((entry) => entry.code);
  get("code-list").replaceChildren(...codes.map((entry) => {
    const row = document.createElement("li");
    const code = document.createElement("code");
    code.textContent = entry.code;
    row.append(code, entry.usedAt ? " · مستخدم" : " · متاح");
    return row;
  }));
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
  action(event.submitter, () => loadCodes({
    method: "POST", body: JSON.stringify({ count }),
  }));
});
get("copy").addEventListener("click", () => action(get("copy"), async () => {
  if (!listedCodes.length) return;
  await navigator.clipboard.writeText(listedCodes.join("\n"));
  message.textContent = `نُسخ ${listedCodes.length} كودًا.`;
}));

try {
  const response = await fetch(`${base}/config`);
  if (!response.ok) throw new Error("تعذّر تحميل إعدادات تسجيل الدخول.");
  identity = getAuth(initializeApp(await response.json()));
  await setPersistence(identity, inMemoryPersistence);
  get("login").addEventListener("click", () => action(get("login"), () =>
    signInWithPopup(identity, new GoogleAuthProvider())));
  get("logout").addEventListener("click", () => action(get("logout"), () => signOut(identity)));
  onAuthStateChanged(identity, async (user) => {
    get("admin").hidden = true;
    get("login").hidden = Boolean(user);
    get("logout").hidden = !user;
    get("rows").replaceChildren();
    get("code-list").replaceChildren();
    listedCodes = [];
    if (!user) return;
    await action(get("logout"), async () => {
      await loadSubscribers();
      showTab("subscribers");
      get("admin").hidden = false;
    });
  });
} catch (error) {
  message.textContent = error.message;
}

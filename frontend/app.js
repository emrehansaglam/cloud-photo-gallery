/* Cloud Photo Gallery front end.
 * - Sign-in: Microsoft Entra ID via MSAL.js (redirect flow)
 * - API: AWS API Gateway (validates the Entra access token)
 * - Uploads: straight to a private S3 bucket using a short-lived presigned URL
 * - Analytics: Google Analytics 4 with custom events (login, upload_photo, delete_photo)
 */
const cfg = window.APP_CONFIG || {};
const API_SCOPE = `api://${cfg.clientId}/access_as_user`;

// ---------- Google Analytics 4 ----------
window.dataLayer = window.dataLayer || [];
function gtag() { window.dataLayer.push(arguments); }
if (cfg.gaMeasurementId) {
  const s = document.createElement("script");
  s.async = true;
  s.src = `https://www.googletagmanager.com/gtag/js?id=${cfg.gaMeasurementId}`;
  document.head.appendChild(s);
  gtag("js", new Date());
  gtag("config", cfg.gaMeasurementId);
}

// ---------- MSAL (Entra ID) ----------
const msalInstance = new msal.PublicClientApplication({
  auth: {
    clientId: cfg.clientId,
    authority: `https://login.microsoftonline.com/${cfg.tenantId}`,
    redirectUri: window.location.origin + "/",
  },
  cache: { cacheLocation: "sessionStorage" },
});

const $ = (id) => document.getElementById(id);

async function getToken() {
  const account = msalInstance.getActiveAccount();
  const request = { scopes: [API_SCOPE], account };
  try {
    return (await msalInstance.acquireTokenSilent(request)).accessToken;
  } catch (e) {
    await msalInstance.acquireTokenRedirect(request);
    throw e;
  }
}

async function api(method, path, body) {
  const token = await getToken();
  const res = await fetch(`${cfg.apiUrl}${path}`, {
    method,
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || data.message || `HTTP ${res.status}`);
  return data;
}

function setStatus(text) { $("status").textContent = text; }

function escapeHtml(s) {
  return String(s || "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

async function loadPhotos() {
  const { photos } = await api("GET", "/photos");
  $("gallery").innerHTML = photos.length ? "" : '<p class="muted">No photos yet. Upload your first one!</p>';
  for (const p of photos) {
    const card = document.createElement("div");
    card.className = "photo";
    const badge = p.status === "processed"
      ? `<span class="badge ok">processed by Lambda ✓ ${p.sizeBytes ? Math.round(p.sizeBytes / 1024) + " KB" : ""}</span>`
      : `<span class="badge">${escapeHtml(p.status)}…</span>`;
    card.innerHTML = `
      <img src="${p.url}" alt="${escapeHtml(p.caption || p.filename)}" loading="lazy" />
      <div class="meta">
        <strong>${escapeHtml(p.caption || p.filename)}</strong>
        ${badge}
        <button class="secondary small" data-id="${p.photoId}">Delete</button>
      </div>`;
    card.querySelector("button").onclick = () => deletePhoto(p.photoId);
    $("gallery").appendChild(card);
  }
  return photos;
}

async function deletePhoto(id) {
  if (!window.confirm("Delete this photo?")) return;
  await api("DELETE", `/photos/${id}`);
  gtag("event", "delete_photo");
  await loadPhotos();
}

async function upload(e) {
  e.preventDefault();
  const file = $("file-input").files[0];
  if (!file) return;
  $("upload-btn").disabled = true;
  try {
    setStatus("Requesting upload URL from the API…");
    const { uploadUrl } = await api("POST", "/photos", {
      filename: file.name,
      contentType: file.type,
      size: file.size,
      caption: $("caption-input").value,
    });

    setStatus("Uploading to private S3 bucket…");
    const put = await fetch(uploadUrl, { method: "PUT", headers: { "Content-Type": file.type }, body: file });
    if (!put.ok) throw new Error(`S3 upload failed (HTTP ${put.status})`);

    // GA4 custom event
    gtag("event", "upload_photo", { file_type: file.type, file_size_kb: Math.round(file.size / 1024) });

    setStatus("Uploaded! Waiting for the S3-triggered Lambda to process it…");
    $("upload-form").reset();
    await loadPhotos();
    // Poll a few times so the "processed" badge appears without a manual refresh
    for (let i = 0; i < 5; i++) {
      await new Promise((r) => setTimeout(r, 2000));
      const photos = await loadPhotos();
      if (photos.every((p) => p.status === "processed")) break;
    }
    setStatus("Done ✓");
  } catch (err) {
    setStatus(`Error: ${err.message}`);
  } finally {
    $("upload-btn").disabled = false;
  }
}

function showSignedIn(account) {
  $("user-name").textContent = account.name || account.username;
  $("login-btn").hidden = true;
  $("logout-btn").hidden = false;
  $("welcome").hidden = true;
  $("app").hidden = false;
  loadPhotos().catch((err) => setStatus(`Error: ${err.message}`));
}

async function init() {
  await msalInstance.initialize();
  const result = await msalInstance.handleRedirectPromise();
  if (result && result.account) {
    msalInstance.setActiveAccount(result.account);
    gtag("event", "login", { method: "Microsoft Entra ID" });
  }
  const account = msalInstance.getActiveAccount() || msalInstance.getAllAccounts()[0];
  if (account) {
    msalInstance.setActiveAccount(account);
    showSignedIn(account);
  }

  $("login-btn").onclick = () => msalInstance.loginRedirect({ scopes: ["openid", "profile", API_SCOPE] });
  $("logout-btn").onclick = () => msalInstance.logoutRedirect();
  $("upload-form").onsubmit = upload;
  $("refresh-btn").onclick = () => loadPhotos();
}

init().catch((err) => {
  console.error(err);
  document.body.insertAdjacentHTML("afterbegin", `<p class="error">Startup error: ${escapeHtml(err.message)}</p>`);
});

"use strict";

const byId = id => document.getElementById(id);
const dialog = byId("browser");
const grid = byId("slides");
const browseButton = byId("browse");
const previewSlider = byId("preview-size");
const compactLayout = matchMedia("(max-width: 640px), (max-height: 480px) and (pointer: coarse)");
const clientId = browserSessionId();
const defaults = { drawerOpen: false, source: "service", serviceId: null, itemId: null, search: "", previewSize: 50 };

let state = null;
let navigation = { ...defaults };
let clientRevision = -1;
let clientInstance = null;
let pendingNavigation = {};
let sendingNavigation = null;
let navigationTimer;
let pollTimer;
let pollNumber = 0;
let lastConnected = 0;
let connectionLost = false;
let sendingCue = false;
let gridSignature = null;
let drawerSignature = null;
let servicesSignature = null;
let dismissTimer;
let focusTitleAfterClosing = false;

function browserSessionId() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, "0")).join("");
  const uuid = [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join("-");
  try {
    const previous = sessionStorage.getItem("screens-remote-tab");
    if (previous) return previous;
    sessionStorage.setItem("screens-remote-tab", uuid);
  } catch { /* One session still works when browser storage is unavailable. */ }
  return uuid;
}

async function request(path, { method = "GET", body, client = false } = {}) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 4500);
  const headers = { Accept: "application/json" };
  if (body !== undefined) headers["Content-Type"] = "application/json";
  if (client) {
    headers["X-Screens-Client"] = clientId;
    headers["X-Screens-Max-Columns"] = String(previewBands());
  }
  try {
    const response = await fetch(path, {
      method, headers, body: body === undefined ? undefined : JSON.stringify(body),
      signal: controller.signal, cache: "no-store", credentials: "same-origin"
    });
    if (!response.ok) {
      const result = await response.json().catch(() => ({}));
      const failure = new Error(typeof result.error === "string" ? result.error : "Request failed.");
      failure.status = response.status;
      throw failure;
    }
    return await response.json();
  } finally {
    clearTimeout(timeout);
  }
}

function updateNavigation(change, delay = 0, redraw = render) {
  navigation = { ...navigation, ...change };
  Object.assign(pendingNavigation, change);
  redraw();
  clearTimeout(navigationTimer);
  navigationTimer = setTimeout(saveNavigation, delay);
}

function adoptNavigation(snapshot, fromPoll = false) {
  if (!snapshot || !Number.isInteger(snapshot.revision)) return;
  if (snapshot.instance !== clientInstance) {
    if (!fromPoll) return;
    clientRevision = -1;
    clientInstance = snapshot.instance;
  }
  if (snapshot.revision < clientRevision) return;
  clientRevision = snapshot.revision;
  navigation = { ...defaults, ...snapshot, ...sendingNavigation, ...pendingNavigation };
}

async function saveNavigation() {
  if (sendingNavigation || clientRevision < 0 || !Object.keys(pendingNavigation).length) return;
  const patch = pendingNavigation;
  const instance = clientInstance;
  pendingNavigation = {};
  sendingNavigation = patch;
  let saved = false;
  try {
    const snapshot = await request("/api/client", {
      method: "POST", client: true, body: { instance, baseRevision: clientRevision, ...patch }
    });
    sendingNavigation = null;
    adoptNavigation(snapshot);
    saved = true;
  } catch (error) {
    // Only browser navigation is retained across reconnects. A slide take is never queued.
    pendingNavigation = { ...patch, ...pendingNavigation };
    if (error.status === 409) void poll();
  } finally {
    sendingNavigation = null;
    render();
    if (saved && Object.keys(pendingNavigation).length) void saveNavigation();
  }
}

function isConnected() {
  return state !== null && lastConnected > 0 && Date.now() - lastConnected < 6500 && !document.hidden;
}

async function poll() {
  clearTimeout(pollTimer);
  const number = ++pollNumber;
  if (document.hidden) return;
  try {
    const [session, client] = await Promise.all([
      request("/api/state"), request("/api/client", { client: true })
    ]);
    if (number !== pollNumber) return;
    state = session;
    if (!lastConnected) gridSignature = null;
    adoptNavigation(client, true);
    lastConnected = Date.now();
    connectionLost = false;
    render();
    void saveNavigation();
  } catch {
    if (number !== pollNumber) return;
    lastConnected = 0;
    connectionLost = true;
    render();
  } finally {
    if (number === pollNumber && !document.hidden) pollTimer = setTimeout(poll, lastConnected ? 950 : 1800);
  }
}

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function defaultService() {
  return state?.services.find(service => service.id === state.activeServiceId) ?? state?.services[0];
}

function drawerService() {
  return state?.services.find(service => service.id === navigation.serviceId) ?? defaultService();
}

function sourceEntry() {
  if (!state) return null;
  const fromLibrary = navigation.source === "library";
  const service = drawerService();
  const items = fromLibrary ? state.library : service?.items ?? [];
  const origin = item => fromLibrary ? item.serviceId ?? null : service.id;
  const selected = items.find(item => item.id === navigation.itemId && (!fromLibrary || origin(item) === navigation.serviceId));
  const live = items.find(item => item.id === state.liveItemId && origin(item) === (state.liveServiceId ?? null));
  const item = selected ?? live ?? items[0];
  return item ? { item, serviceId: origin(item) } : null;
}

function statusFor(entry, slide) {
  if (!entry || !state) return "";
  if (state.liveItemId === entry.item.id && state.liveSlideId === slide.id &&
      (state.liveServiceId ?? null) === entry.serviceId) return "live";
  if (state.nextItemId === entry.item.id && state.nextSlideId === slide.id &&
      (state.nextServiceId ?? null) === entry.serviceId) return "next";
  return "";
}

function slideButton(slide, index, entry) {
  const button = element("button", "slide");
  button.type = "button";
  const preview = element("span", "thumbnail");
  preview.setAttribute("aria-hidden", "true");
  const fallback = element("span", "preview-text", slide.text || "");
  preview.append(fallback);
  if (slide.thumbnail) {
    const image = element("img");
    image.alt = "";
    image.loading = index < 6 ? "eager" : "lazy";
    image.decoding = "async";
    image.addEventListener("error", () => image.remove(), { once: true });
    image.src = slide.thumbnail;
    preview.append(image);
  }
  const caption = element("span", "caption");
  caption.append(
    element("span", "ordinal", String(index + 1).padStart(2, "0")),
    element("span", "section-label", slide.label || "Slide"),
    element("span", "cue-status")
  );
  button.append(preview, caption);
  button.addEventListener("click", () => takeSlide(entry, slide));
  return button;
}

function previewBands() {
  return compactLayout.matches ? 3 : 5;
}

function renderPreviewSize() {
  const size = navigation.previewSize;
  const bands = previewBands();
  const position = bands * size / 100;
  const band = Math.min(bands - 1, Math.floor(position));
  const columns = bands - band;
  // Tighten the gutters while sliding within a band so the thumbnails also grow between column changes.
  const spacing = 1 - (position - band);
  grid.style.setProperty("--preview-columns", String(columns));
  grid.style.setProperty("--preview-gap", (4 + 18 * spacing) + "px");
  grid.style.setProperty("--preview-inset", (10 * spacing) + "px");
  previewSlider.value = size;
  previewSlider.setAttribute("aria-valuetext", size + "%, " + columns + (columns === 1 ? " column" : " columns"));
  byId("smaller-previews").disabled = size <= 0;
  byId("larger-previews").disabled = size >= 100;
}

function setPreviewSize(value) {
  const size = Math.max(0, Math.min(100, Math.round(value * 10) / 10));
  updateNavigation({ previewSize: size }, 150, renderPreviewSize);
}

function renderGrid() {
  const entry = sourceEntry();
  const item = entry?.item;
  const slides = item?.slides ?? [];
  byId("item-title").textContent = item?.title || "Slides";
  byId("slide-count").textContent = item ? slides.length + (slides.length === 1 ? " slide" : " slides") : "";
  const signature = JSON.stringify([entry?.serviceId, item?.id, slides]);
  if (signature !== gridSignature) {
    gridSignature = signature;
    grid.replaceChildren(...slides.map((slide, index) => slideButton(slide, index, entry)));
  }
  const connected = isConnected();
  slides.forEach((slide, index) => {
    const button = grid.children[index];
    const status = statusFor(entry, slide);
    const label = status === "live" ? "Live" : status === "next" ? "Up next" : "";
    if (status) button.dataset.state = status;
    else delete button.dataset.state;
    button.querySelector(".cue-status").textContent = label.toUpperCase();
    button.setAttribute("aria-label", [index + 1, slide.label, slide.text, label].filter(Boolean).join(". "));
    button.disabled = !connected || sendingCue;
  });
  const empty = byId("empty");
  empty.hidden = slides.length > 0 || (!state && connectionLost);
  empty.textContent = !state ? "Loading slides…" :
    item ? "This presentation has no slides." : "Open the menu to choose a presentation.";
}

async function takeSlide(entry, slide) {
  if (sendingCue || !isConnected()) return;
  sendingCue = true;
  byId("notice").hidden = true;
  renderGrid();
  try {
    await request("/api/take", {
      method: "POST", body: { serviceId: entry.serviceId, itemId: entry.item.id, slideId: slide.id }
    });
  } catch (error) {
    const notice = byId("notice");
    notice.textContent = error.status ? error.message : "Couldn’t confirm the slide change. Check the live marker before tapping again.";
    notice.hidden = false;
  } finally {
    sendingCue = false;
    await poll();
  }
}

function openLibraryDrawer() {
  if (dialog.open) {
    clearTimeout(dismissTimer);
    delete dialog.dataset.closing;
    return;
  }
  dialog.showModal();
  byId(navigation.source === "library" ? "library-tab" : "service-tab").focus({ preventScroll: true });
}

function closeLibraryDrawer() {
  if (!dialog.open || dialog.hasAttribute("data-closing")) return;
  dialog.dataset.closing = "";
  const delay = window.matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 165;
  dismissTimer = setTimeout(() => {
    dialog.close();
    delete dialog.dataset.closing;
    if (focusTitleAfterClosing) byId("item-title").focus({ preventScroll: true });
    else browseButton.focus({ preventScroll: true });
    focusTitleAfterClosing = false;
  }, delay);
}

function renderDrawer() {
  browseButton.setAttribute("aria-expanded", String(navigation.drawerOpen));
  if (!navigation.drawerOpen) {
    closeLibraryDrawer();
    return;
  }
  openLibraryDrawer();
  const fromLibrary = navigation.source === "library";
  byId("service-tab").setAttribute("aria-pressed", String(!fromLibrary));
  byId("library-tab").setAttribute("aria-pressed", String(fromLibrary));
  const search = byId("search");
  if (search.value !== navigation.search) search.value = navigation.search;
  const services = state?.services ?? [];
  const names = JSON.stringify(services.map(service => [service.id, service.name]));
  if (names !== servicesSignature) {
    servicesSignature = names;
    byId("services").replaceChildren(...services.map(service => new Option(service.name, service.id)));
  }
  const service = drawerService();
  byId("service-choice").hidden = fromLibrary || services.length < 2;
  byId("services").value = service?.id ?? "";
  const items = fromLibrary ? state?.library ?? [] : service?.items ?? [];
  const query = search.value.trim().toLocaleLowerCase();
  const matches = items.filter(item => !query || [item.title, item.section].some(value => value?.toLocaleLowerCase().includes(query)));
  const entry = sourceEntry();
  const key = JSON.stringify([fromLibrary, service?.id, state?.activeServiceId, query, entry?.item.id, entry?.serviceId,
    matches.map(item => [item.id, item.title, item.section, item.serviceId, item.slides.length]), names]);
  if (key === drawerSignature) return;
  drawerSignature = key;
  const list = byId("drawer-list");
  const fragment = new DocumentFragment();
  let group = null;
  for (const item of matches) {
    const origin = fromLibrary ? item.serviceId ?? null : service.id;
    const heading = fromLibrary ? services.find(candidate => candidate.id === origin)?.name ?? "Saved presentations" : item.section || service.name;
    if (heading !== group) {
      group = heading;
      fragment.append(element("h3", null, heading));
    }
    const row = element("button", "item-row");
    row.type = "button";
    if (entry?.item.id === item.id && entry.serviceId === origin) row.setAttribute("aria-current", "true");
    const count = element("span", "item-count", String(item.slides.length));
    count.setAttribute("aria-label", item.slides.length + " slides");
    row.append(element("span", "item-title", item.title), count);
    row.addEventListener("click", () => {
      byId("notice").hidden = true;
      focusTitleAfterClosing = true;
      updateNavigation({ source: fromLibrary ? "library" : "service", serviceId: origin, itemId: item.id, drawerOpen: false });
      window.scrollTo(0, 0);
    });
    fragment.append(row);
  }
  if (!matches.length) fragment.append(element("p", "empty", query ? "No matching presentations." : "No presentations available."));
  list.replaceChildren(fragment);
}

function render() {
  byId("connection").hidden = !connectionLost;
  renderPreviewSize();
  renderGrid();
  renderDrawer();
}

browseButton.addEventListener("click", () => updateNavigation({ drawerOpen: true }));
previewSlider.addEventListener("input", () => setPreviewSize(previewSlider.valueAsNumber));
byId("smaller-previews").addEventListener("click", () => setPreviewSize(navigation.previewSize - 100 / previewBands()));
byId("larger-previews").addEventListener("click", () => setPreviewSize(navigation.previewSize + 100 / previewBands()));
compactLayout.addEventListener("change", renderPreviewSize);
byId("close-browser").addEventListener("click", () => updateNavigation({ drawerOpen: false }));
dialog.addEventListener("cancel", event => {
  event.preventDefault();
  updateNavigation({ drawerOpen: false });
});
dialog.addEventListener("click", event => {
  if (event.target === dialog && event.clientX > dialog.getBoundingClientRect().right) updateNavigation({ drawerOpen: false });
});
function changeSource(source) {
  if (navigation.source !== source) updateNavigation({ source, search: "", serviceId: source === "service" ? defaultService()?.id ?? null : null, itemId: null });
}
byId("service-tab").addEventListener("click", () => changeSource("service"));
byId("library-tab").addEventListener("click", () => changeSource("library"));
byId("search").addEventListener("input", event => updateNavigation({ search: event.target.value }, 180));
byId("services").addEventListener("change", event => updateNavigation({ serviceId: event.target.value, itemId: null, search: "" }));
document.addEventListener("visibilitychange", () => {
  lastConnected = 0;
  render();
  void poll();
});
window.addEventListener("online", poll);
window.addEventListener("offline", () => { lastConnected = 0; connectionLost = true; render(); });
window.addEventListener("pageshow", event => { if (event.persisted) void poll(); });
void poll();

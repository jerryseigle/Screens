// Screens Web, the browser version of Screens served by the church's Screens Cloud: prepare a workspace (services,
// slides and display assignments) and run the service from anywhere through a computer running Screens. Edits are
// saved straight to the church's cloud services, so they work while every computer is off. Running goes through a Mac
// with Let Screens Web run this Mac turned on (Settings › Remote Control). The internal mode is still called remote.

type Json = Record<string, any>;

interface SyncedRecord { rev: number; data: Json | null; deleted: boolean; edited_by?: string }
interface Workspace { id: string; name: string }
interface Display { id: string; key: string; name: string; system_name: string; width: number; height: number; connected: boolean }
interface Computer { id: string; name: string; displays: Display[] }

const LAYERS = ["slide", "media", "video", "overlay", "message", "announcement", "audio"] as const;
const LAYER_TITLES: Record<string, string> = { slide: "Slide", media: "Media", video: "Video", overlay: "Overlays", message: "Messages", announcement: "Announcements", audio: "Audio" };
const THEME_COLORS: Record<string, [string, string]> = {
  aurora: ["#1d2b64", "#5a3f8c"], gathering: ["#3a2a1c", "#7a4b2a"], ember: ["#3b0d0c", "#a33a1d"], ocean: ["#06223a", "#0f5f7a"],
  dusk: ["#2a1838", "#a0506a"], forest: ["#0c2416", "#2f6b46"], ink: ["#0b0b0f", "#26262e"],
};

const state = {
  token: localStorage.getItem("screens.token") ?? "",
  device: null as Json | null,
  workspaces: [] as Workspace[],
  workspaceID: localStorage.getItem("screens.workspace") ?? "",
  records: new Map<string, SyncedRecord>(),
  seq: 0,
  computers: [] as Computer[],
  mode: (localStorage.getItem("screens.mode") as "prepare" | "remote") ?? "prepare",
  serviceKey: "",
  itemID: "",
  slideID: "",
  live: null as Json | null,
  hosts: [] as string[],
  socket: null as WebSocket | null,
  status: "Connecting…",
  error: "",
  toast: "",
  pending: new Map<string, number>(),
  results: new Map<string, (value: Json) => void>(),
};

const app = document.getElementById("app")!;

// MARK: Server

async function api(path: string, options: RequestInit = {}): Promise<any> {
  const response = await fetch(path, {
    ...options,
    headers: { "content-type": "application/json", ...(state.token ? { authorization: `Bearer ${state.token}` } : {}), ...(options.headers ?? {}) },
  });
  const body: any = await response.json().catch(() => ({}));
  if (response.status === 401 && state.token) {
    signOut("This browser was removed from the church's cloud setup. Join again with a new code.");
  }
  if (!response.ok) throw new Error(body.error ?? "The cloud services did not answer. Check the internet connection.");
  return body;
}

async function join(code: string, name: string) {
  const result = await api("/api/join", { method: "POST", body: JSON.stringify({ code, name, kind: "browser" }) });
  state.token = result.token;
  localStorage.setItem("screens.token", result.token);
  history.replaceState(null, "", location.pathname);
  await start();
}

function signOut(message = "") {
  localStorage.removeItem("screens.token");
  state.token = "";
  state.socket?.close();
  state.error = message;
  render();
}

async function start() {
  if (!state.token) return render();
  try {
    state.device = await api("/api/me");
    state.workspaces = await api("/api/workspaces");
    state.computers = await api("/api/computers");
    if (!state.workspaces.some((workspace) => workspace.id === state.workspaceID)) state.workspaceID = state.workspaces[0]?.id ?? "";
    await openWorkspace(state.workspaceID);
  } catch (error) {
    state.status = "Offline";
    state.error = (error as Error).message;
    render();
  }
}

async function openWorkspace(id: string) {
  state.socket?.close();
  state.workspaceID = id;
  localStorage.setItem("screens.workspace", id);
  state.records.clear();
  state.seq = 0;
  state.live = null;
  state.hosts = [];
  state.serviceKey = "";
  if (!id) return render();
  await pull();
  connect();
}

async function pull() {
  const result = await api(`/api/w/${state.workspaceID}/changes?since=${state.seq}`);
  for (const record of result.records) {
    state.records.set(record.key, { rev: record.rev, data: record.deleted || !record.data ? null : JSON.parse(record.data), deleted: record.deleted, edited_by: record.edited_by });
  }
  state.seq = result.seq;
  state.status = "Up to date";
  pickDefaults();
  render();
}

function connect() {
  const scheme = location.protocol === "https:" ? "wss" : "ws";
  const socket = new WebSocket(`${scheme}://${location.host}/api/w/${state.workspaceID}/socket?token=${encodeURIComponent(state.token)}`);
  state.socket = socket;
  socket.onmessage = (event) => {
    const message = JSON.parse(event.data);
    if (message.type === "hello") { state.live = message.live; state.hosts = message.hosts; if (message.seq > state.seq) pull(); else render(); }
    if (message.type === "changed" && message.seq > state.seq) pull();
    if (message.type === "media") retryMissingPhotos();
    if (message.type === "live") { state.live = message.live; render(); }
    if (message.type === "hosts") { state.hosts = message.hosts; render(); }
    if (message.type === "result") { state.results.get(message.id)?.(message); state.results.delete(message.id); }
  };
  socket.onclose = () => {
    if (state.socket !== socket) return;
    state.status = "Offline";
    render();
    setTimeout(() => { if (state.socket === socket) { pull().then(connect).catch(() => socket.onclose?.(new CloseEvent("close"))); } }, 4000);
  };
}

/// Saves one record. Typing is gathered for half a second so a burst of keys is one change.
function save(key: string, data: Json | null, immediately = false) {
  const record = state.records.get(key);
  state.records.set(key, { rev: record?.rev ?? 0, data, deleted: data === null });
  render();
  clearTimeout(state.pending.get(key));
  const send = async () => {
    state.pending.delete(key);
    state.status = "Saving…";
    renderStatus();
    try {
      const base = state.records.get(key)?.rev ?? 0;
      const result = await api(`/api/w/${state.workspaceID}/push`, {
        method: "POST",
        body: JSON.stringify({ changes: [{ key, base_rev: base, data: data === null ? null : JSON.stringify(data), deleted: data === null, edited_at: Date.now() }] }),
      });
      const outcome = result.results[0];
      if (outcome.outcome === "kept_newer") showToast("Someone changed this more recently. Their version was kept, and yours is under Replaced changes.");
      await pull();
    } catch (error) {
      state.status = "Not saved";
      showToast((error as Error).message);
    }
  };
  if (immediately) send(); else state.pending.set(key, window.setTimeout(send, 500));
}

/// Runs a Screens command on the computer that accepts remote control.
function remote(name: string, args: Json = {}): Promise<Json> {
  return new Promise((resolve) => {
    if (!state.socket || state.socket.readyState !== WebSocket.OPEN) { showToast("Not connected. Check the internet connection."); return resolve({ ok: false }); }
    const id = crypto.randomUUID();
    state.results.set(id, (message) => { if (!message.ok) showToast(message.error ?? "The computer running Screens could not do that."); resolve(message); });
    state.socket.send(JSON.stringify({ type: "command", id, name, args }));
  });
}

// MARK: Records

function values(prefix: string): Json[] {
  return [...state.records.entries()].filter(([key, record]) => key.startsWith(prefix) && record.data && !record.deleted).map(([, record]) => record.data!);
}

function services(): { key: string; data: Json }[] {
  // A record this version cannot read, such as one from a newer Screens, is left out rather than breaking the page.
  return [...state.records.entries()].filter(([key, record]) => key.startsWith("service:") && Array.isArray(record.data?.items)
    && record.data!.items.every((item: Json) => Array.isArray(item?.slides)))
    .map(([key, record]) => ({ key, data: record.data! }))
    .sort((a, b) => String(a.data.scheduledDate ?? "9999").localeCompare(String(b.data.scheduledDate ?? "9999")) || String(a.data.title).localeCompare(String(b.data.title)));
}

function currentService(): Json | null { return state.records.get(state.serviceKey)?.data ?? null; }
function currentItem(): Json | null { return currentService()?.items?.find((item: Json) => item.id === state.itemID) ?? null; }
function currentSlide(): Json | null { return currentItem()?.slides?.find((slide: Json) => slide.id === state.slideID) ?? null; }

function pickDefaults() {
  const list = services();
  if (!state.records.get(state.serviceKey)?.data) {
    const livePlan = state.live?.state?.service_id ? `service:${state.live.state.service_id}` : "";
    state.serviceKey = list.find((entry) => entry.key === livePlan)?.key ?? list[0]?.key ?? "";
  }
  const service = currentService();
  if (service && !service.items.some((item: Json) => item.id === state.itemID)) state.itemID = service.items[0]?.id ?? "";
  const item = currentItem();
  if (item && !item.slides.some((slide: Json) => slide.id === state.slideID)) state.slideID = item.slides[0]?.id ?? "";
}

function editService(change: (service: Json) => void, immediately = true) {
  const service = structuredClone(currentService());
  if (!service) return;
  change(service);
  save(state.serviceKey, service, immediately);
}

function newID(): string { return crypto.randomUUID().toUpperCase(); }

// MARK: Photos

/// Photos behind slides, fetched from the cloud once each and shown from memory. "" while one is on its way or when it
/// isn't in the cloud yet; a word from the cloud that media changed tries the missing ones again.
const photos = new Map<string, string>();
const photoQueue: string[] = [];
let photosLoading = 0;

function photo(asset: Json | undefined): string {
  if (!asset || !String(asset.mimeType).startsWith("image/")) return "";
  const key = `${state.workspaceID}/${asset.id}`;
  if (!photos.has(key)) {
    photos.set(key, "");
    photoQueue.push(key);
    loadPhotos();
  }
  return photos.get(key) ?? "";
}

async function loadPhotos() {
  // A few at a time, so a long service doesn't ask for everything at once.
  while (photosLoading < 3 && photoQueue.length) {
    const key = photoQueue.shift()!;
    const [workspace, media] = key.split("/");
    if (workspace !== state.workspaceID) { photos.delete(key); continue; }
    photosLoading += 1;
    fetch(`/api/w/${workspace}/media/${encodeURIComponent(media)}`, { headers: { authorization: `Bearer ${state.token}` } })
      .then(async (response) => {
        if (!response.ok) return;
        photos.set(key, URL.createObjectURL(await response.blob()));
        render();
      })
      .catch(() => undefined)
      .finally(() => { photosLoading -= 1; loadPhotos(); });
  }
}

function retryMissingPhotos() {
  for (const [key, url] of photos) if (!url && !photoQueue.includes(key)) photos.delete(key);
  render();
}

// MARK: Rendering

function escape(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (character) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[character]!);
}

// Redrawing while someone types would move their cursor, so the page waits until the field loses focus.
let redrawWaiting = false;
function render() {
  const focused = document.activeElement;
  if (state.token && focused && app.contains(focused) && (focused.tagName === "TEXTAREA" || (focused.tagName === "INPUT" && (focused as HTMLInputElement).type !== "date"))) {
    redrawWaiting = true;
    return;
  }
  redrawWaiting = false;
  draw();
}
app.addEventListener("focusout", () => setTimeout(() => { if (redrawWaiting) render(); }));

function draw() {
  if (!state.token) return renderJoin();
  const workspace = state.workspaces.find((entry) => entry.id === state.workspaceID);
  app.innerHTML = `
    <div class="shell">
      <header class="toolbar glass">
        <span class="brand">SCREENS WEB</span>
        <select class="field" style="width:auto" data-change="workspace" aria-label="Workspace">
          ${state.workspaces.map((entry) => `<option value="${escape(entry.id)}" ${entry.id === state.workspaceID ? "selected" : ""}>${escape(entry.name)}</option>`).join("")}
          ${state.workspaces.length ? "" : "<option>No workspaces yet</option>"}
        </select>
        <div class="tabs" role="tablist">
          <button class="${state.mode === "prepare" ? "on" : ""}" data-action="mode" data-value="prepare">Prepare</button>
          <button class="${state.mode === "remote" ? "on" : ""}" data-action="mode" data-value="remote">Run</button>
        </div>
        <span class="spacer"></span>
        <span id="status" class="detail">${escape(state.status)}</span>
        ${state.hosts.length ? `<span class="pill next" title="This computer lets Screens Web run its service">${escape(state.hosts[0])}</span>` : `<span class="pill" title="No computer lets Screens Web run it right now">No church computer</span>`}
        <button class="button small" data-action="sign-out" title="Remove this browser from the church's cloud setup">Leave</button>
      </header>
      ${workspace ? `<div class="main">
        <aside class="panel glass">${renderServices()}</aside>
        <main class="workspace">${renderSlides()}</main>
        <aside class="panel glass">${state.mode === "remote" ? renderRemote() : renderInspector()}</aside>
      </div>` : `<div class="empty glass panel">There are no workspaces yet. Create one in Screens on a Mac under Settings › Cloud.</div>`}
    </div>
    ${state.toast ? `<div class="toast glass">${escape(state.toast)}</div>` : ""}`;
}

function renderStatus() {
  const element = document.getElementById("status");
  if (element) element.textContent = state.status;
}

function renderJoin() {
  const code = new URLSearchParams(location.hash.slice(1)).get("join") ?? "";
  app.innerHTML = `
    <form class="join glass" data-submit="join">
      <div class="brand">SCREENS WEB</div>
      <div class="page-title">Join with an invite</div>
      <p class="detail">Open the invite link someone sent you, or enter its code. Invites are made in Screens on a Mac, in Settings › Cloud.</p>
      <label class="row"><span>Code</span><input class="field" name="code" value="${escape(code)}" placeholder="ABC-123" autocomplete="one-time-code" required></label>
      <label class="row"><span>Name for this browser</span><input class="field" name="name" value="${escape(localStorage.getItem("screens.name") ?? "Browser")}" required></label>
      ${state.error ? `<p class="error">${escape(state.error)}</p>` : ""}
      <div class="actions"><button class="button primary" type="submit">Join</button></div>
    </form>`;
}

function renderServices(): string {
  const list = services();
  const library = [...state.records.entries()].filter(([key, record]) => key.startsWith("presentation:") && record.data).map(([, record]) => record.data!);
  return `
    <h2>Services</h2>
    <div class="list">${list.map((entry) => `
      <button class="${entry.key === state.serviceKey ? "selected" : ""}" data-action="service" data-value="${escape(entry.key)}">
        <span>${escape(entry.data.title)}</span><span class="meta">${escape(entry.data.scheduledDate ?? "")}</span>
      </button>`).join("") || `<p class="detail">No services yet.</p>`}</div>
    ${state.mode === "prepare" && currentService() ? `
      <h3>Service</h3>
      <label class="row"><span>Title</span><input class="field" data-input="service-title" value="${escape(currentService()!.title)}"></label>
      <label class="row"><span>Date</span><input class="field" type="date" data-input="service-date" value="${escape(currentService()!.scheduledDate ?? "")}"></label>` : ""}
    <h3>Library</h3>
    <div class="list">${library.map((presentation) => `
      <button data-action="add-presentation" data-value="${escape(presentation.id)}" title="Add to the selected service">
        <span>${escape(presentation.item?.title)}</span><span class="meta">Add</span>
      </button>`).join("") || `<p class="detail">Presentations saved to the library appear here.</p>`}</div>`;
}

function renderSlides(): string {
  const service = currentService();
  if (!service) return `<div class="empty">Choose a service.</div>`;
  const liveSlides = new Set<string>((state.live?.state?.outputs ?? []).map((output: Json) => output.slide_id).filter(Boolean));
  return `
    <div class="page-title">${escape(service.title)}</div>
    <p class="detail">${state.mode === "remote" ? "Click a slide to show it on the displays following the service." : "Select a slide to edit it. Changes save as you type."}</p>
    <div class="items">${service.items.map((item: Json, index: number) => `
      <section>
        <div class="item-head">
          <button class="button small ${item.id === state.itemID ? "primary" : ""}" data-action="item" data-value="${escape(item.id)}">${escape(item.title)}</button>
          <span class="detail">${escape(item.kind)} · ${item.slides.length} slide${item.slides.length === 1 ? "" : "s"}</span>
          ${state.mode === "prepare" ? `<span class="spacer"></span>
            <button class="button small" data-action="item-up" data-value="${index}" ${index === 0 ? "disabled" : ""} title="Move up">↑</button>
            <button class="button small" data-action="item-down" data-value="${index}" ${index === service.items.length - 1 ? "disabled" : ""} title="Move down">↓</button>` : ""}
        </div>
        <div class="grid">${item.slides.map((slide: Json, slideIndex: number) => `
          <button class="slide ${slide.id === state.slideID ? "selected" : ""} ${liveSlides.has(slide.id) ? "live" : ""}" data-action="slide" data-item="${escape(item.id)}" data-value="${escape(slide.id)}">
            ${renderSlideFrame(slide, service)}
            <div class="caption">${liveSlides.has(slide.id) ? `<span class="pill live">Live</span>` : ""}<span>${slideIndex + 1}. ${escape(slide.label)}</span></div>
          </button>`).join("")}</div>
      </section>`).join("")}</div>`;
}

/// Draws the words of a slide over its photo or color, the way the slide grid in Screens does. A video, and a photo
/// that isn't in the cloud yet, shows the slide's color in its place.
function renderSlideFrame(slide: Json, service: Json): string {
  const [from, to] = THEME_COLORS[slide.theme] ?? THEME_COLORS.ink;
  const background = slide.backgroundColor ? slide.backgroundColor : `linear-gradient(135deg, ${from}, ${to})`;
  const asset = slide.backgroundMediaID ? service.media?.find((entry: Json) => entry.id === slide.backgroundMediaID) : undefined;
  const picture = photo(asset);
  const texts = (slide.objects ?? []).filter((object: Json) => !object.kind || object.kind === "text");
  return `<div class="frame" style="background:${escape(background)}">
    ${picture ? `<img src="${escape(picture)}" alt="" style="position:absolute;inset:0;width:100%;height:100%;object-fit:cover">` : asset ? `<span class="pill" style="position:absolute;left:6px;top:6px">Media</span>` : ""}
    ${texts.map((object: Json) => `<div class="text" style="left:${object.x * 100}%;top:${object.y * 100}%;width:${(object.width ?? 0.9) * 100}%;color:${escape(object.color)};font-size:calc(${object.fontSize} / 1080 * 100cqh)">${escape(object.text)}</div>`).join("")}
  </div>`;
}

function renderInspector(): string {
  const item = currentItem();
  const slide = currentSlide();
  const outputs = values("output:");
  const displays = state.computers.flatMap((computer) => computer.displays.map((display) => ({ ...display, computer: computer.name })));
  return `
    ${item ? `<h2>${escape(item.title)}</h2>
      <label class="row"><span>Presentation name</span><input class="field" data-input="item-title" value="${escape(item.title)}"></label>
      <div class="actions"><button class="button small" data-action="item-remove">Remove from service</button></div>` : ""}
    ${slide ? `<h3>Slide</h3>
      <label class="row"><span>Label</span><input class="field" data-input="slide-label" value="${escape(slide.label)}"></label>
      ${(slide.objects ?? []).filter((object: Json) => !object.kind || object.kind === "text").map((object: Json) => `
        <label class="row"><span>Text</span><textarea class="field" data-input="slide-text" data-value="${escape(object.id)}">${escape(object.text)}</textarea></label>`).join("")}
      <label class="row"><span>Stage notes</span><textarea class="field" data-input="slide-notes">${escape(slide.stageNotes ?? "")}</textarea></label>
      <div class="actions">
        <button class="button small" data-action="slide-add">Add slide</button>
        <button class="button small" data-action="slide-duplicate">Duplicate</button>
        <button class="button small" data-action="slide-up">Move earlier</button>
        <button class="button small" data-action="slide-down">Move later</button>
        <button class="button small" data-action="slide-delete">Delete</button>
      </div>` : ""}
    <h3>Displays</h3>
    <p class="detail">Choose which screen each output goes to. That computer puts it there when Screens opens.</p>
    ${outputs.map((output) => `
      <div class="card">
        <div class="card-head"><strong>${escape(output.name)}</strong></div>
        <select class="field" data-change="output-display" data-value="${escape(output.id)}" aria-label="Screen for ${escape(output.name)}">
          <option value="">Not assigned</option>
          ${displays.map((display) => `<option value="${escape(display.id)}" ${output.assignedScreen === display.id ? "selected" : ""}>${escape(display.name)} · ${escape(display.computer)}</option>`).join("")}
        </select>
      </div>`).join("") || `<p class="detail">Outputs appear after a Mac opens this workspace.</p>`}
    <h3>Screens on your computers</h3>
    ${state.computers.map((computer) => `
      <div class="card">
        <div class="card-head"><strong>${escape(computer.name)}</strong></div>
        ${computer.displays.map((display) => `
          <label class="row"><span>${escape(display.system_name)} · ${display.width}×${display.height} ${display.connected ? "" : "· not connected"}</span>
          <input class="field" data-change="display-name" data-computer="${escape(computer.id)}" data-value="${escape(display.key)}" value="${escape(display.name)}"></label>`).join("") || `<p class="detail">No displays reported yet.</p>`}
      </div>`).join("") || `<p class="detail">Screens appear after Screens opens on each computer.</p>`}`;
}

function renderRemote(): string {
  const live = state.live?.state;
  if (!state.hosts.length) {
    return `<h2>Run</h2><p class="detail">No church computer is letting Screens Web run it. On the computer running the service, turn on Let Screens Web run this Mac in Settings › Remote Control.</p>`;
  }
  return `
    <div class="transport glass">
      <button class="button" data-action="remote-step" data-value="previous_slide">Previous</button>
      <button class="button primary" data-action="remote-step" data-value="next_slide">Next</button>
    </div>
    ${(live?.outputs ?? []).map((output: Json) => {
      const active = new Set<string>(output.layers ?? []);
      return `<div class="card">
        <div class="card-head"><strong>${escape(output.name)}</strong>${active.size ? `<span class="pill live">Live</span>` : `<span class="pill">Clear</span>`}</div>
        <div class="detail">${escape(output.content_summary || "Nothing showing")}</div>
        <div class="layers">
          ${LAYERS.map((layer) => `<button class="${active.has(layer) ? "active" : ""}" ${active.has(layer) ? "" : "disabled"} data-action="remote-clear-layer" data-output="${escape(output.id)}" data-value="${layer}">${LAYER_TITLES[layer]}</button>`).join("")}
          <button class="${active.size ? "active" : ""}" ${active.size ? "" : "disabled"} data-action="remote-clear-all" data-output="${escape(output.id)}">Clear All</button>
        </div>
      </div>`;
    }).join("")}`;
}

function showToast(message: string) {
  state.toast = message;
  render();
  setTimeout(() => { if (state.toast === message) { state.toast = ""; render(); } }, 4000);
}

// MARK: Actions

function moveSlide(offset: number) {
  editService((service) => {
    const item = service.items.find((entry: Json) => entry.id === state.itemID);
    const index = item.slides.findIndex((slide: Json) => slide.id === state.slideID);
    const target = index + offset;
    if (index < 0 || target < 0 || target >= item.slides.length) return;
    item.slides.splice(target, 0, item.slides.splice(index, 1)[0]);
  });
}

function copySlide(slide: Json, emptyText: boolean): Json {
  const copy = structuredClone(slide);
  copy.id = newID();
  copy.objects = (copy.objects ?? []).map((object: Json) => ({ ...object, id: newID(), text: emptyText && (!object.kind || object.kind === "text") ? "" : object.text, spans: emptyText ? undefined : object.spans }));
  if (emptyText) { copy.label = "New slide"; delete copy.stageNotes; delete copy.chords; }
  return copy;
}

function insertSlide(emptyText: boolean) {
  const slide = currentSlide();
  if (!slide) return;
  const copy = copySlide(slide, emptyText);
  editService((service) => {
    const item = service.items.find((entry: Json) => entry.id === state.itemID);
    item.slides.splice(item.slides.findIndex((entry: Json) => entry.id === slide.id) + 1, 0, copy);
  });
  state.slideID = copy.id;
  render();
}

app.addEventListener("click", (event) => {
  const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action]");
  if (!target) return;
  const value = target.dataset.value ?? "";
  switch (target.dataset.action) {
    case "mode": state.mode = value as "prepare" | "remote"; localStorage.setItem("screens.mode", value); render(); break;
    case "sign-out": if (confirm("Remove this browser from the church's cloud setup? You will need a new code to join again.")) signOut(); break;
    case "service": state.serviceKey = value; state.itemID = ""; pickDefaults(); render(); break;
    case "item": state.itemID = value; state.slideID = ""; pickDefaults(); render(); break;
    case "slide":
      state.itemID = target.dataset.item ?? ""; state.slideID = value; render();
      if (state.mode === "remote") remote("take_service_slide", { slide_id: value });
      break;
    case "item-up": case "item-down": {
      const index = Number(value);
      const offset = target.dataset.action === "item-up" ? -1 : 1;
      editService((service) => service.items.splice(index + offset, 0, service.items.splice(index, 1)[0]));
      break;
    }
    case "item-remove":
      if (confirm("Remove this presentation from the service?")) editService((service) => { service.items = service.items.filter((item: Json) => item.id !== state.itemID); });
      state.itemID = ""; pickDefaults(); render();
      break;
    case "add-presentation": {
      const presentation = values("presentation:").find((entry) => entry.id === value);
      if (!presentation || !currentService()) break;
      const item = structuredClone(presentation.item);
      item.id = newID();
      item.slides = item.slides.map((slide: Json) => copySlide(slide, false));
      editService((service) => {
        service.items.push(item);
        // Photos the presentation uses travel with it, without their pictures, which stay on the computers.
        for (const asset of presentation.media ?? []) if (!service.media.some((entry: Json) => entry.id === asset.id)) service.media.push(asset);
      });
      showToast(`Added ${item.title}.`);
      break;
    }
    case "slide-add": insertSlide(true); break;
    case "slide-duplicate": insertSlide(false); break;
    case "slide-up": moveSlide(-1); break;
    case "slide-down": moveSlide(1); break;
    case "slide-delete": {
      const item = currentItem();
      if (!item || item.slides.length < 2) { showToast("A presentation needs at least one slide."); break; }
      editService((service) => { const entry = service.items.find((candidate: Json) => candidate.id === state.itemID); entry.slides = entry.slides.filter((slide: Json) => slide.id !== state.slideID); });
      state.slideID = ""; pickDefaults(); render();
      break;
    }
    case "remote-step": remote("step_workspace_playback", { action: value }); break;
    case "remote-clear-layer": remote("clear_output_channel", { output_id: target.dataset.output, channel: value }); break;
    case "remote-clear-all": remote("clear_output", { output_id: target.dataset.output }); break;
  }
});

app.addEventListener("input", (event) => {
  const target = event.target as HTMLInputElement;
  const kind = target.dataset.input;
  if (!kind) return;
  const text = target.value;
  editService((service) => {
    const item = service.items.find((entry: Json) => entry.id === state.itemID);
    const slide = item?.slides.find((entry: Json) => entry.id === state.slideID);
    if (kind === "service-title" && text.trim()) service.title = text;
    if (kind === "service-date") { if (text) service.scheduledDate = text; else delete service.scheduledDate; }
    if (kind === "item-title" && item && text.trim()) item.title = text;
    if (kind === "slide-label" && slide) slide.label = text;
    if (kind === "slide-notes" && slide) slide.stageNotes = text || undefined;
    if (kind === "slide-text" && slide) {
      const object = slide.objects.find((entry: Json) => entry.id === target.dataset.value);
      if (object) { object.text = text; delete object.spans; }
    }
  }, false);
});

app.addEventListener("change", async (event) => {
  const target = event.target as HTMLSelectElement | HTMLInputElement;
  switch (target.dataset.change) {
    case "workspace": await openWorkspace(target.value); break;
    case "output-display": {
      const key = `output:${target.dataset.value}`;
      const output = structuredClone(state.records.get(key)?.data);
      if (!output) break;
      if (target.value) output.assignedScreen = target.value; else delete output.assignedScreen;
      save(key, output, true);
      break;
    }
    case "display-name": {
      if (!target.value.trim()) break;
      await api(`/api/computers/${encodeURIComponent(target.dataset.computer ?? "")}/displays/${encodeURIComponent(target.dataset.value ?? "")}`, { method: "PATCH", body: JSON.stringify({ name: target.value }) })
        .catch((error) => showToast(error.message));
      state.computers = await api("/api/computers");
      break;
    }
  }
});

app.addEventListener("submit", async (event) => {
  event.preventDefault();
  const form = event.target as HTMLFormElement;
  const data = new FormData(form);
  localStorage.setItem("screens.name", String(data.get("name")));
  try {
    state.error = "";
    await join(String(data.get("code")), String(data.get("name")));
  } catch (error) {
    state.error = (error as Error).message;
    renderJoin();
  }
});

start();

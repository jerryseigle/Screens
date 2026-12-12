import { DurableObject } from "cloudflare:workers";
import { deleteStoredMedia } from "./media";
import * as google from "./google";
import { cleanName, Device, Env, HttpError, KEEP_DELETED_DAYS, randomToken, sha256, StorageKind } from "./shared";

/// How long an invite can last. The short code is typed by hand; the longer ones are links, so their codes are too
/// long to guess.
const INVITE_LENGTHS: Record<string, { minutes: number; characters: number }> = {
  "15_minutes": { minutes: 15, characters: 6 },
  "1_day": { minutes: 24 * 60, characters: 20 },
  "7_days": { minutes: 7 * 24 * 60, characters: 20 },
};

/// Where media is kept, as every joined device may see it. The Google sign-in itself is never included.
export interface StorageState {
  kind: StorageKind | null;
  /// A new setup chooses storage before its first workspace or invite. Setups from before that rule carry on.
  required: boolean;
  /// The storage everything is being copied to, while an owner is switching.
  moving_to: StorageKind | null;
  google_connected: boolean;
  google_account: string | null;
  /// "signed_out" when Google stopped accepting the sign-in, so an owner has to sign in again.
  google_problem: string | null;
  cloudflare_connected: boolean;
  /// Written on each file in Google Drive, so a second setup that uses the same Google account never takes this one's
  /// files for its own.
  setup_id: string;
}

/// An image, video or audio file in Recently Deleted. A purged one is only remembered, so a computer that was off for months
/// still removes its copy and never uploads it back.
export interface DeletedMedia {
  workspace_id: string;
  media_id: string;
  name: string;
  mime_type: string;
  byte_count: number;
  deleted_at: string;
  deleted_by: string;
  delete_after: string;
  purged: boolean;
}

const KEEP_DELETED_MS = KEEP_DELETED_DAYS * 24 * 60 * 60 * 1000;

/// What a setup shares across every workspace: the workspaces themselves, the computers and their remembered
/// displays, the devices allowed in, where media is kept, and what was recently deleted. There is one
/// Directory for each cloud setup.
export class Directory extends DurableObject<Env> {
  private sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, owner INTEGER NOT NULL,
        token_hash TEXT NOT NULL UNIQUE, created_at TEXT NOT NULL, last_seen TEXT);
      CREATE TABLE IF NOT EXISTS join_codes (code TEXT PRIMARY KEY, expires_at INTEGER NOT NULL, created_by TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS workspaces (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at TEXT NOT NULL, position INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS computers (id TEXT PRIMARY KEY, name TEXT NOT NULL, updated_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS displays (computer_id TEXT NOT NULL, key TEXT NOT NULL, system_name TEXT NOT NULL, name TEXT NOT NULL,
        width INTEGER NOT NULL, height INTEGER NOT NULL, connected INTEGER NOT NULL, updated_at TEXT NOT NULL, PRIMARY KEY (computer_id, key));
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS device_permissions (device_id TEXT PRIMARY KEY, can_invite INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS deleted_media (workspace_id TEXT NOT NULL, media_id TEXT NOT NULL, name TEXT NOT NULL, mime_type TEXT NOT NULL,
        byte_count INTEGER NOT NULL, deleted_at INTEGER NOT NULL, deleted_by TEXT NOT NULL, restore TEXT, purged INTEGER NOT NULL,
        PRIMARY KEY (workspace_id, media_id));
    `);
  }

  // MARK: Devices

  async authenticate(token: string): Promise<Device | null> {
    const row = this.sql.exec(`SELECT id, name, kind, owner, COALESCE(can_invite, 0) AS can_invite FROM devices
      LEFT JOIN device_permissions ON device_id = id WHERE token_hash = ?`, await sha256(token)).toArray()[0];
    if (!row) return null;
    const now = new Date().toISOString();
    this.sql.exec("UPDATE devices SET last_seen = ? WHERE id = ?", now, row.id);
    return { id: String(row.id), name: String(row.name), kind: row.kind as Device["kind"], owner: row.owner === 1, can_invite: row.owner === 1 || row.can_invite === 1 };
  }

  /// A computer that just set up or picked up the cloud services from a Cloudflare sign-in joins as an owner.
  async addOwner(name: string): Promise<{ device: Device; token: string }> {
    const count = (table: string) => Number(this.sql.exec(`SELECT COUNT(*) AS total FROM ${table}`).one().total);
    // A brand new setup picks its storage before anything syncs. One that already has workspaces or storage carries on.
    if (!count("devices") && !count("workspaces") && !this.storage().kind) this.setMeta("storage_required", "1");
    return this.addDevice(cleanName(name, "computer"), "mac", true);
  }

  /// Makes an invite. Each works once, for as long as whoever made it chose.
  async createJoinCode(by: Device, lasts = "15_minutes"): Promise<object> {
    if (!by.owner && !by.can_invite) throw new HttpError(403, "This computer can't invite others. Ask someone with the Cloudflare login to turn on Can invite others for it.");
    this.requireStorage();
    const length = INVITE_LENGTHS[lasts];
    if (!length) throw new HttpError(400, "Choose 15_minutes, 1_day or 7_days.");
    const now = Date.now();
    this.sql.exec("DELETE FROM join_codes WHERE expires_at < ?", now);
    const alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
    // Values past the last whole run of the alphabet are thrown away so every letter is equally likely.
    let raw = "";
    while (raw.length < length.characters) {
      for (const value of crypto.getRandomValues(new Uint8Array(32))) {
        if (value < 248 && raw.length < length.characters) raw += alphabet[value % alphabet.length];
      }
    }
    const code = grouped(raw);
    const expires = now + length.minutes * 60 * 1000;
    this.sql.exec("INSERT INTO join_codes (code, expires_at, created_by) VALUES (?, ?, ?)", code, expires, by.id);
    return { code, expires_at: new Date(expires).toISOString() };
  }

  /// Invites still waiting to be used: all of them for an owner, and its own for another device that may invite.
  async listJoinCodes(by: Device): Promise<object[]> {
    return this.sql.exec(`SELECT code, expires_at, created_by, name FROM join_codes LEFT JOIN devices ON devices.id = created_by
      WHERE expires_at >= ? ORDER BY expires_at`, Date.now()).toArray()
      .filter((row) => by.owner || row.created_by === by.id)
      .map((row) => ({ code: row.code, expires_at: new Date(Number(row.expires_at)).toISOString(), made_by: row.name ?? "" }));
  }

  async cancelJoinCode(by: Device, code: string): Promise<void> {
    const row = this.sql.exec("SELECT created_by FROM join_codes WHERE code = ?", code).toArray()[0];
    if (!row) throw new HttpError(404, "That invite was already used or has ended.");
    if (!by.owner && row.created_by !== by.id) throw new HttpError(403, "Only an owner can cancel someone else's invite.");
    this.sql.exec("DELETE FROM join_codes WHERE code = ?", code);
  }

  /// Trades a join code for a device token. Repeated wrong codes lock joining for ten minutes.
  async join(code: string, name: string, kind: string): Promise<{ device: Device; token: string }> {
    const now = Date.now();
    const lock = Number(this.meta("join_locked_until") ?? 0);
    if (lock > now) throw new HttpError(429, "Too many wrong codes. Wait ten minutes, then try again.");
    const formatted = grouped(String(code ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 40));
    const row = this.sql.exec("SELECT code FROM join_codes WHERE code = ? AND expires_at >= ?", formatted, now).toArray()[0];
    if (!row) {
      const failures = (this.meta("join_failures") ?? "").split(",").map(Number).filter((time) => time > now - 10 * 60 * 1000);
      failures.push(now);
      this.setMeta("join_failures", failures.join(","));
      if (failures.length >= 10) this.setMeta("join_locked_until", String(now + 10 * 60 * 1000));
      throw new HttpError(403, "That invite is not valid. Each one works once, and it may have ended. Ask for a new one.");
    }
    this.sql.exec("DELETE FROM join_codes WHERE code = ?", formatted);
    const deviceKind = kind === "mac" || kind === "browser" ? kind : "other";
    return this.addDevice(cleanName(name, "device"), deviceKind, false);
  }

  async listDevices(): Promise<object[]> {
    return this.sql.exec(`SELECT id, name, kind, owner, created_at, last_seen, COALESCE(can_invite, 0) AS can_invite FROM devices
      LEFT JOIN device_permissions ON device_id = id ORDER BY created_at`).toArray()
      .map((row) => ({ ...row, owner: row.owner === 1, can_invite: row.owner === 1 || row.can_invite === 1 }));
  }

  /** Owners remove any device; any device can remove itself when it leaves. */
  async removeDevice(by: Device, id: string): Promise<void> {
    if (by.id !== id) this.requireOwner(by);
    if (!this.sql.exec("SELECT id FROM devices WHERE id = ?", id).toArray().length) throw new HttpError(404, "That device is not in this setup.");
    this.sql.exec("DELETE FROM devices WHERE id = ?", id);
    this.sql.exec("DELETE FROM device_permissions WHERE device_id = ?", id);
    // Invites it made that nobody has used end with it.
    this.sql.exec("DELETE FROM join_codes WHERE created_by = ?", id);
  }

  /// Can invite others: lets a device that joined with an invite make invites too.
  async setCanInvite(by: Device, id: string, allowed: boolean): Promise<void> {
    this.requireOwner(by);
    if (!this.sql.exec("SELECT id FROM devices WHERE id = ?", id).toArray().length) throw new HttpError(404, "That device is not in this setup.");
    this.sql.exec(`INSERT INTO device_permissions (device_id, can_invite) VALUES (?, ?)
      ON CONFLICT(device_id) DO UPDATE SET can_invite = excluded.can_invite`, id, allowed ? 1 : 0);
    if (!allowed) this.sql.exec("DELETE FROM join_codes WHERE created_by = ? AND created_by IN (SELECT id FROM devices WHERE owner = 0)", id);
  }

  async renameDevice(by: Device, id: string, name: string): Promise<void> {
    if (by.id !== id) this.requireOwner(by);
    this.sql.exec("UPDATE devices SET name = ? WHERE id = ?", cleanName(name, "device"), id);
  }

  // MARK: Workspaces

  async listWorkspaces(): Promise<object[]> {
    return this.sql.exec("SELECT id, name, created_at FROM workspaces ORDER BY position, created_at").toArray();
  }

  async hasWorkspace(id: string): Promise<boolean> {
    return this.sql.exec("SELECT id FROM workspaces WHERE id = ?", id).toArray().length > 0;
  }

  async createWorkspace(name: string): Promise<object> {
    this.requireStorage();
    const clean = cleanName(name, "workspace");
    this.requireUniqueWorkspaceName(clean);
    const id = crypto.randomUUID();
    const position = Number(this.sql.exec("SELECT COALESCE(MAX(position), 0) + 1 AS next FROM workspaces").one().next);
    const created = new Date().toISOString();
    this.sql.exec("INSERT INTO workspaces (id, name, created_at, position) VALUES (?, ?, ?, ?)", id, clean, created, position);
    return { id, name: clean, created_at: created };
  }

  async renameWorkspace(id: string, name: string): Promise<void> {
    const clean = cleanName(name, "workspace");
    this.requireUniqueWorkspaceName(clean, id);
    this.sql.exec("UPDATE workspaces SET name = ? WHERE id = ?", clean, id);
  }

  async deleteWorkspace(id: string): Promise<void> {
    this.sql.exec("DELETE FROM workspaces WHERE id = ?", id);
    this.sql.exec("DELETE FROM deleted_media WHERE workspace_id = ?", id);
  }

  // MARK: Storage for media

  async storageState(): Promise<StorageState> {
    return this.storage();
  }

  private storage(): StorageState {
    const cloudflare = Boolean(this.env.MEDIA);
    // A setup that turned on Cloudflare storage before there was a choice has nothing saved, only the bucket.
    const kind = (this.meta("storage") as StorageKind | undefined) ?? (cloudflare ? "cloudflare" : null);
    return {
      kind,
      required: this.meta("storage_required") === "1",
      moving_to: (this.meta("moving_to") as StorageKind | undefined) ?? null,
      google_connected: this.meta("google_refresh") !== undefined,
      google_account: this.meta("google_account") ?? null,
      google_problem: this.meta("google_problem") ?? null,
      cloudflare_connected: cloudflare,
      setup_id: this.setupID(),
    };
  }

  private setupID(): string {
    const saved = this.meta("setup_id");
    if (saved) return saved;
    const id = crypto.randomUUID();
    this.setMeta("setup_id", id);
    return id;
  }

  /// Keeps an owner's Google sign-in here, where every joined computer can borrow a short pass from it. The sign-in
  /// itself is never given out. The first storage connected becomes the one in use.
  async connectGoogle(by: Device, refreshToken: string, clientID: string, replace: boolean): Promise<StorageState> {
    this.requireOwner(by, "Only a computer signed in to Cloudflare can choose where media is kept.");
    if (!refreshToken || !clientID) throw new HttpError(400, "Sign in to Google again.");
    const pass = await google.refresh(this.env, refreshToken, clientID);
    const about = await google.about(this.env, pass.token);
    const state = this.storage();
    const inUse = state.kind === "google_drive" || state.moving_to === "google_drive";
    if (inUse && state.google_account && about.account && state.google_account !== about.account && !replace) {
      throw new HttpError(409, `Media is kept in ${state.google_account}'s Google Drive. Sign in with that account, or choose to use ${about.account} instead.`);
    }
    this.setMeta("google_refresh", refreshToken);
    this.setMeta("google_client", clientID);
    this.setMeta("google_account", about.account);
    this.setMeta("google_access", JSON.stringify(pass));
    this.clearMeta("google_problem");
    if (!state.kind) this.setMeta("storage", "google_drive");
    return this.storage();
  }

  /// A pass a joined computer uses with Google for up to an hour, so files go straight to Drive. It opens only
  /// Screens' own hidden area. A removed computer gets no more of them.
  async googlePass(): Promise<{ token: string; expires_at: number }> {
    const saved = JSON.parse(this.meta("google_access") ?? "null") as { token: string; expires_at: number } | null;
    if (saved && saved.expires_at > Date.now() + 5 * 60 * 1000) return saved;
    const refreshToken = this.meta("google_refresh");
    const clientID = this.meta("google_client");
    if (!refreshToken || !clientID) throw new HttpError(409, "Google Drive isn't connected. An owner connects it in Settings › Cloud.");
    if (this.meta("google_problem")) throw new HttpError(409, google.SIGN_IN_AGAIN);
    try {
      const pass = await google.refresh(this.env, refreshToken, clientID);
      this.setMeta("google_access", JSON.stringify(pass));
      return pass;
    } catch (error) {
      if (error instanceof google.SignedOut) this.setMeta("google_problem", "signed_out");
      throw error;
    }
  }

  /// Google refused a pass that should still work, so the sign-in was taken back. The next request finds out.
  async forgetGooglePass(): Promise<void> {
    this.clearMeta("google_access");
  }

  /// Starts or stops switching storage. Nothing changes for anyone until finishMove; an owner's computer copies every
  /// file across first.
  async startMove(by: Device, to: StorageKind | null): Promise<StorageState> {
    this.requireOwner(by, "Only a computer signed in to Cloudflare can choose where media is kept.");
    const state = this.storage();
    if (to === null || to === state.kind) this.clearMeta("moving_to");
    else {
      if (to === "google_drive" && !state.google_connected) throw new HttpError(409, "Connect Google Drive first.");
      if (to === "cloudflare" && !state.cloudflare_connected) throw new HttpError(409, "Turn on Cloudflare storage first.");
      // Cloudflare storage from before there was a choice is in use without being saved as the choice.
      if (state.kind) this.setMeta("storage", state.kind);
      this.setMeta("moving_to", to);
    }
    return this.storage();
  }

  async finishMove(by: Device): Promise<StorageState> {
    this.requireOwner(by, "Only a computer signed in to Cloudflare can choose where media is kept.");
    const to = this.storage().moving_to;
    if (!to) throw new HttpError(409, "Nothing is being moved.");
    this.setMeta("storage", to);
    this.clearMeta("moving_to");
    return this.storage();
  }

  /// Gives the Google sign-in back once nothing is kept there.
  async disconnectGoogle(): Promise<void> {
    const refreshToken = this.meta("google_refresh");
    for (const key of ["google_refresh", "google_client", "google_account", "google_access", "google_problem"]) this.clearMeta(key);
    if (refreshToken) await google.revoke(this.env, refreshToken);
  }

  private requireStorage() {
    const state = this.storage();
    if (state.required && !state.kind) throw new HttpError(409, "Choose where media is kept first, in Settings › Cloud.");
  }

  // MARK: Recently Deleted

  /// Everything deleted from one workspace, or from all of them, newest first, with files that are already gone for
  /// good so a computer that was off still drops its copy.
  async deletedMedia(workspace?: string): Promise<DeletedMedia[]> {
    return this.sql.exec("SELECT * FROM deleted_media WHERE ? = '' OR workspace_id = ? ORDER BY deleted_at DESC", workspace ?? "", workspace ?? "").toArray()
      .map((row) => ({
        workspace_id: String(row.workspace_id), media_id: String(row.media_id), name: String(row.name), mime_type: String(row.mime_type),
        byte_count: Number(row.byte_count), deleted_at: new Date(Number(row.deleted_at)).toISOString(), deleted_by: String(row.deleted_by),
        delete_after: new Date(Number(row.deleted_at) + KEEP_DELETED_MS).toISOString(), purged: row.purged === 1,
      }));
  }

  /// Puts an image, video or audio file in Recently Deleted. `restore` is what its slides looked like, so it can go back on them.
  async deleteMedia(by: Device, workspace: string, media: string, details: { name?: unknown; mime_type?: unknown; byte_count?: unknown; restore?: unknown }): Promise<object> {
    const restore = typeof details.restore === "string" ? details.restore : null;
    if (restore && restore.length > 1_500_000) throw new HttpError(413, "That file is used in too many places to delete at once.");
    const now = Date.now();
    this.sql.exec(`INSERT INTO deleted_media (workspace_id, media_id, name, mime_type, byte_count, deleted_at, deleted_by, restore, purged)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0) ON CONFLICT(workspace_id, media_id) DO UPDATE SET name = excluded.name, mime_type = excluded.mime_type,
      byte_count = excluded.byte_count, deleted_at = excluded.deleted_at, deleted_by = excluded.deleted_by, restore = excluded.restore, purged = 0`,
      workspace, media, String(details.name ?? media).slice(0, 300), String(details.mime_type ?? "application/octet-stream").slice(0, 100),
      Math.max(0, Number(details.byte_count) || 0), now, by.name, restore);
    await this.scheduleCleanup();
    return { deleted_at: new Date(now).toISOString() };
  }

  /// What Restore needs to put a deleted media file back on its slides.
  async deletedMediaDetails(workspace: string, media: string): Promise<{ restore: string | null }> {
    const row = this.sql.exec("SELECT restore, purged FROM deleted_media WHERE workspace_id = ? AND media_id = ?", workspace, media).toArray()[0];
    if (!row) throw new HttpError(404, "That file isn't in Recently Deleted.");
    if (row.purged === 1) throw new HttpError(410, "That file was deleted for good.");
    return { restore: row.restore as string | null };
  }

  /// Takes an image, video or audio file out of Recently Deleted because it is in use again.
  async keepMedia(workspace: string, media: string): Promise<void> {
    this.sql.exec("DELETE FROM deleted_media WHERE workspace_id = ? AND media_id = ?", workspace, media);
  }

  /// Delete Now: the file goes for good, and only its name stays so no computer uploads it back.
  async purgeMedia(by: Device, workspace: string, media: string): Promise<void> {
    this.requireOwner(by, "Only a computer signed in to Cloudflare can delete a file for good. It leaves Recently Deleted by itself after 30 days.");
    if (!this.sql.exec("SELECT media_id FROM deleted_media WHERE workspace_id = ? AND media_id = ?", workspace, media).toArray().length) {
      throw new HttpError(404, "That file isn't in Recently Deleted.");
    }
    await this.purge(workspace, media);
  }

  private async purge(workspace: string, media: string) {
    await deleteStoredMedia(this.env, this.storage(), () => this.googlePass(), workspace, media);
    this.sql.exec("UPDATE deleted_media SET purged = 1, restore = NULL WHERE workspace_id = ? AND media_id = ?", workspace, media);
  }

  /// Wakes when the oldest file in Recently Deleted reaches its 30 days.
  private async scheduleCleanup(notBefore = 0) {
    const oldest = this.sql.exec("SELECT MIN(deleted_at) AS oldest FROM deleted_media WHERE purged = 0").one().oldest;
    if (oldest !== null) await this.ctx.storage.setAlarm(Math.max(Number(oldest) + KEEP_DELETED_MS, notBefore, Date.now() + 1000));
  }

  async alarm(): Promise<void> {
    const due = this.sql.exec("SELECT workspace_id, media_id FROM deleted_media WHERE purged = 0 AND deleted_at <= ? ORDER BY deleted_at LIMIT 10",
      Date.now() - KEEP_DELETED_MS).toArray();
    try {
      for (const row of due) await this.purge(String(row.workspace_id), String(row.media_id));
      await this.scheduleCleanup();
    } catch (error) {
      // Google may be signed out or not answering. The files stay in Recently Deleted and are tried again later.
      console.error(error instanceof Error ? error.message : String(error));
      await this.scheduleCleanup(Date.now() + 6 * 60 * 60 * 1000);
    }
  }

  // MARK: Computers and their displays

  /// A computer reports the displays connected to it now. Displays it reported before stay remembered, marked
  /// not connected, so they can be chosen from home while the church computer is off.
  async reportComputer(by: Device, id: string, name: string, displays: { key: string; system_name: string; width: number; height: number }[]): Promise<void> {
    if (by.kind !== "mac") throw new HttpError(403, "Only a computer running Screens can report its displays.");
    const now = new Date().toISOString();
    const existing = this.sql.exec("SELECT name FROM computers WHERE id = ?", id).toArray()[0];
    if (existing) this.sql.exec("UPDATE computers SET updated_at = ? WHERE id = ?", now, id);
    else this.sql.exec("INSERT INTO computers (id, name, updated_at) VALUES (?, ?, ?)", id, cleanName(name, "computer"), now);
    this.sql.exec("UPDATE displays SET connected = 0 WHERE computer_id = ?", id);
    for (const display of displays.slice(0, 32)) {
      const key = String(display.key ?? "").slice(0, 120);
      if (!key) continue;
      const systemName = String(display.system_name ?? "Display").slice(0, 120);
      const known = this.sql.exec("SELECT key FROM displays WHERE computer_id = ? AND key = ?", id, key).toArray().length > 0;
      if (known) {
        this.sql.exec("UPDATE displays SET system_name = ?, width = ?, height = ?, connected = 1, updated_at = ? WHERE computer_id = ? AND key = ?",
          systemName, Math.round(display.width) || 0, Math.round(display.height) || 0, now, id, key);
      } else {
        this.sql.exec("INSERT INTO displays (computer_id, key, system_name, name, width, height, connected, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, ?)",
          id, key, systemName, systemName, Math.round(display.width) || 0, Math.round(display.height) || 0, now);
      }
    }
  }

  async listComputers(): Promise<object[]> {
    const displays = this.sql.exec("SELECT * FROM displays ORDER BY name").toArray();
    return this.sql.exec("SELECT id, name, updated_at FROM computers ORDER BY name").toArray().map((computer) => ({
      ...computer,
      displays: displays.filter((display) => display.computer_id === computer.id).map((display) => ({
        id: `${display.computer_id}/${display.key}`, key: display.key, name: display.name, system_name: display.system_name,
        width: display.width, height: display.height, connected: display.connected === 1, updated_at: display.updated_at,
      })),
    }));
  }

  async renameComputer(id: string, name: string): Promise<void> {
    this.requireComputer(id);
    this.sql.exec("UPDATE computers SET name = ? WHERE id = ?", cleanName(name, "computer"), id);
  }

  async removeComputer(id: string): Promise<void> {
    this.requireComputer(id);
    this.sql.exec("DELETE FROM displays WHERE computer_id = ?", id);
    this.sql.exec("DELETE FROM computers WHERE id = ?", id);
  }

  async renameDisplay(computerID: string, key: string, name: string): Promise<void> {
    this.requireDisplay(computerID, key);
    this.sql.exec("UPDATE displays SET name = ? WHERE computer_id = ? AND key = ?", cleanName(name, "display"), computerID, key);
  }

  async forgetDisplay(computerID: string, key: string): Promise<void> {
    this.requireDisplay(computerID, key);
    this.sql.exec("DELETE FROM displays WHERE computer_id = ? AND key = ?", computerID, key);
  }

  // MARK: Helpers

  private async addDevice(name: string, kind: Device["kind"], owner: boolean): Promise<{ device: Device; token: string }> {
    const token = randomToken();
    const device: Device = { id: crypto.randomUUID(), name, kind, owner, can_invite: owner };
    this.sql.exec("INSERT INTO devices (id, name, kind, owner, token_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      device.id, name, kind, owner ? 1 : 0, await sha256(token), new Date().toISOString());
    return { device, token };
  }

  private requireOwner(device: Device, message = "Only a computer signed in to Cloudflare can manage devices.") {
    if (!device.owner) throw new HttpError(403, message);
  }

  private requireUniqueWorkspaceName(name: string, except?: string) {
    const clash = this.sql.exec("SELECT id FROM workspaces WHERE lower(name) = lower(?) AND id != ?", name, except ?? "").toArray();
    if (clash.length) throw new HttpError(409, `A workspace named ${name} already exists.`);
  }

  private requireComputer(id: string) {
    if (!this.sql.exec("SELECT id FROM computers WHERE id = ?", id).toArray().length) throw new HttpError(404, "That computer is not in this setup.");
  }

  private requireDisplay(computerID: string, key: string) {
    if (!this.sql.exec("SELECT key FROM displays WHERE computer_id = ? AND key = ?", computerID, key).toArray().length) {
      throw new HttpError(404, "That display is not remembered.");
    }
  }

  private meta(key: string): string | undefined {
    const row = this.sql.exec("SELECT value FROM meta WHERE key = ?", key).toArray()[0];
    return row ? String(row.value) : undefined;
  }

  private setMeta(key: string, value: string) {
    this.sql.exec("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", key, value);
  }

  private clearMeta(key: string) {
    this.sql.exec("DELETE FROM meta WHERE key = ?", key);
  }
}

/// Writes a code in the groups it is shown in: ABC-123, or ABCDE-12345-ABCDE-12345 for a longer invite.
function grouped(raw: string): string {
  const size = raw.length === 6 ? 3 : 5;
  return (raw.match(new RegExp(`.{1,${size}}`, "g")) ?? []).join("-");
}

import { DurableObject } from "cloudflare:workers";
import { cleanName, Device, Env, HttpError, randomToken, sha256 } from "./shared";

/// What a church shares across every workspace: the workspaces themselves, the computers and their remembered
/// displays, and the devices allowed in. There is one Directory for each cloud setup.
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
    `);
  }

  // MARK: Devices

  async authenticate(token: string): Promise<Device | null> {
    const row = this.sql.exec("SELECT id, name, kind, owner FROM devices WHERE token_hash = ?", await sha256(token)).toArray()[0];
    if (!row) return null;
    const now = new Date().toISOString();
    this.sql.exec("UPDATE devices SET last_seen = ? WHERE id = ?", now, row.id);
    return { id: String(row.id), name: String(row.name), kind: row.kind as Device["kind"], owner: row.owner === 1 };
  }

  /// A computer that just set up or picked up the cloud services from a Cloudflare sign-in joins as an owner.
  async addOwner(name: string): Promise<{ device: Device; token: string }> {
    return this.addDevice(cleanName(name, "computer"), "mac", true);
  }

  async createJoinCode(by: Device): Promise<{ code: string; expires_at: string }> {
    this.requireOwner(by);
    const now = Date.now();
    this.sql.exec("DELETE FROM join_codes WHERE expires_at < ?", now);
    const alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
    const values = crypto.getRandomValues(new Uint8Array(6));
    const raw = [...values].map((value) => alphabet[value % alphabet.length]).join("");
    const code = `${raw.slice(0, 3)}-${raw.slice(3)}`;
    const expires = now + 15 * 60 * 1000;
    this.sql.exec("INSERT INTO join_codes (code, expires_at, created_by) VALUES (?, ?, ?)", code, expires, by.id);
    return { code, expires_at: new Date(expires).toISOString() };
  }

  /// Trades a join code for a device token. Repeated wrong codes lock joining for ten minutes.
  async join(code: string, name: string, kind: string): Promise<{ device: Device; token: string }> {
    const now = Date.now();
    const lock = Number(this.meta("join_locked_until") ?? 0);
    if (lock > now) throw new HttpError(429, "Too many wrong codes. Wait ten minutes, then try again.");
    const normalized = String(code ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");
    const formatted = normalized.length === 6 ? `${normalized.slice(0, 3)}-${normalized.slice(3)}` : "";
    const row = this.sql.exec("SELECT code FROM join_codes WHERE code = ? AND expires_at >= ?", formatted, now).toArray()[0];
    if (!row) {
      const failures = (this.meta("join_failures") ?? "").split(",").map(Number).filter((time) => time > now - 10 * 60 * 1000);
      failures.push(now);
      this.setMeta("join_failures", failures.join(","));
      if (failures.length >= 10) this.setMeta("join_locked_until", String(now + 10 * 60 * 1000));
      throw new HttpError(403, "That code is not valid. Codes work once and last 15 minutes.");
    }
    this.sql.exec("DELETE FROM join_codes WHERE code = ?", formatted);
    const deviceKind = kind === "mac" || kind === "browser" ? kind : "other";
    return this.addDevice(cleanName(name, "device"), deviceKind, false);
  }

  async listDevices(): Promise<object[]> {
    return this.sql.exec("SELECT id, name, kind, owner, created_at, last_seen FROM devices ORDER BY created_at").toArray()
      .map((row) => ({ ...row, owner: row.owner === 1 }));
  }

  /** Owners remove any device; any device can remove itself when it leaves. */
  async removeDevice(by: Device, id: string): Promise<void> {
    if (by.id !== id) this.requireOwner(by);
    if (!this.sql.exec("SELECT id FROM devices WHERE id = ?", id).toArray().length) throw new HttpError(404, "That device is not in this setup.");
    this.sql.exec("DELETE FROM devices WHERE id = ?", id);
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
    const device: Device = { id: crypto.randomUUID(), name, kind, owner };
    this.sql.exec("INSERT INTO devices (id, name, kind, owner, token_hash, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      device.id, name, kind, owner ? 1 : 0, await sha256(token), new Date().toISOString());
    return { device, token };
  }

  private requireOwner(device: Device) {
    if (!device.owner) throw new HttpError(403, "Only a computer signed in to Cloudflare can invite or remove devices.");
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
}

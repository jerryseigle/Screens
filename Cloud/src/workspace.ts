import { DurableObject } from "cloudflare:workers";
import { Env, HttpError } from "./shared";

/// One saved piece of a workspace, such as a service, a theme or a Look, as JSON text.
interface RecordChange {
  key: string;
  /// The revision this computer last saw. Zero for a record it believes is new.
  base_rev: number;
  data: string | null;
  deleted?: boolean;
  /// When the change was made on the computer, in milliseconds. Decides which of two competing edits wins.
  edited_at: number;
}

const MAX_RECORD = 1_900_000;
const MAX_REPLACED = 200;

/// Everything in one workspace, kept in order. Each edit gets the next revision number from here, not from any
/// computer's clock, so a computer that was off catches up instead of overwriting newer work. Connected computers
/// and browsers hear about changes at once over a WebSocket, which also carries remote control.
export class Workspace extends DurableObject<Env> {
  private sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS records (key TEXT PRIMARY KEY, rev INTEGER NOT NULL, data TEXT, deleted INTEGER NOT NULL,
        edited_at INTEGER NOT NULL, edited_by TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS records_rev ON records (rev);
      CREATE TABLE IF NOT EXISTS replaced (id INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT NOT NULL, data TEXT, deleted INTEGER NOT NULL,
        edited_at INTEGER NOT NULL, edited_by TEXT NOT NULL, replaced_at INTEGER NOT NULL, replaced_by TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
    `);
  }

  private get seq(): number {
    const row = this.sql.exec("SELECT value FROM meta WHERE key = 'seq'").toArray()[0];
    return row ? Number(row.value) : 0;
  }

  private nextSeq(): number {
    const next = this.seq + 1;
    this.sql.exec("INSERT INTO meta (key, value) VALUES ('seq', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", String(next));
    return next;
  }

  async changes(since: number): Promise<object> {
    const records = this.sql.exec("SELECT key, rev, data, deleted, edited_at, edited_by FROM records WHERE rev > ? ORDER BY rev", since).toArray()
      .map((row) => ({ ...row, deleted: row.deleted === 1 }));
    return { seq: this.seq, records };
  }

  /// Applies edits from one device. When another device changed the same record since this one last saw it, the
  /// edit made later wins and the other is kept under Replaced changes so it can be brought back.
  async push(changes: RecordChange[], editor: string): Promise<object> {
    if (!Array.isArray(changes) || changes.length > 500) throw new HttpError(400, "Send between 1 and 500 changes at a time.");
    const results: object[] = [];
    let changed = false;
    this.ctx.storage.transactionSync(() => {
      for (const change of changes) {
        const key = String(change.key ?? "");
        if (!/^[a-z]+:[^\s]{1,200}$/.test(key)) throw new HttpError(400, `The record name ${key} is not valid.`);
        const deleted = change.deleted === true;
        const data = deleted ? null : String(change.data ?? "");
        if (data && data.length > MAX_RECORD) throw new HttpError(413, `${key} is too large to sync. Split it into smaller presentations.`);
        const editedAt = Number(change.edited_at) || Date.now();
        const current = this.sql.exec("SELECT rev, data, deleted, edited_at, edited_by FROM records WHERE key = ?", key).toArray()[0];
        if (current && (current.deleted === 1) === deleted && current.data === data) {
          results.push({ key, rev: current.rev, outcome: "unchanged" });
          continue;
        }
        if (!current && deleted) {
          results.push({ key, rev: 0, outcome: "unchanged" });
          continue;
        }
        const fresh = current ? Number(current.rev) === Number(change.base_rev) : true;
        if (!fresh && current && editedAt < Number(current.edited_at)) {
          this.keepReplaced(key, data, deleted, editedAt, editor, String(current.edited_by));
          results.push({ key, rev: current.rev, outcome: "kept_newer" });
          continue;
        }
        if (!fresh && current) {
          this.keepReplaced(key, current.data as string | null, current.deleted === 1, Number(current.edited_at), String(current.edited_by), editor);
        }
        const rev = this.nextSeq();
        this.sql.exec(`INSERT INTO records (key, rev, data, deleted, edited_at, edited_by) VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT(key) DO UPDATE SET rev = excluded.rev, data = excluded.data, deleted = excluded.deleted,
          edited_at = excluded.edited_at, edited_by = excluded.edited_by`, key, rev, data, deleted ? 1 : 0, editedAt, editor);
        changed = true;
        results.push({ key, rev, outcome: fresh ? "accepted" : "replaced_other" });
      }
    });
    if (changed) this.broadcast({ type: "changed", seq: this.seq });
    return { seq: this.seq, results };
  }

  async replaced(): Promise<object[]> {
    return this.sql.exec("SELECT id, key, deleted, edited_at, edited_by, replaced_at, replaced_by, data FROM replaced ORDER BY id DESC").toArray()
      .map((row) => ({ ...row, deleted: row.deleted === 1 }));
  }

  async discardReplaced(id: number): Promise<void> {
    this.sql.exec("DELETE FROM replaced WHERE id = ?", id);
  }

  /// Tells every connected computer and browser something, such as that media changed.
  async announce(message: { type: string }): Promise<void> {
    this.broadcast(message);
  }

  /// Removes everything when the workspace is deleted.
  async destroy(): Promise<void> {
    for (const socket of this.ctx.getWebSockets()) socket.close(4000, "This workspace was deleted.");
    await this.ctx.storage.deleteAll();
  }

  private keepReplaced(key: string, data: string | null, deleted: boolean, editedAt: number, editedBy: string, replacedBy: string) {
    this.sql.exec("INSERT INTO replaced (key, data, deleted, edited_at, edited_by, replaced_at, replaced_by) VALUES (?, ?, ?, ?, ?, ?, ?)",
      key, data, deleted ? 1 : 0, editedAt, editedBy, Date.now(), replacedBy);
    this.sql.exec("DELETE FROM replaced WHERE id NOT IN (SELECT id FROM replaced ORDER BY id DESC LIMIT ?)", MAX_REPLACED);
  }

  // MARK: Live connection and remote control

  /// Accepts a WebSocket from a device the Worker already checked. A Mac with remote control turned on connects
  /// as the host: it shares what is live and runs commands sent from a browser.
  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const role = url.searchParams.get("role") === "host" ? "host" : "client";
    const deviceName = request.headers.get("x-device-name") ?? "Device";
    const pair = new WebSocketPair();
    const socketID = crypto.randomUUID();
    this.ctx.acceptWebSocket(pair[1], [role, `sock:${socketID}`, `name:${deviceName.slice(0, 80)}`]);
    const live = await this.ctx.storage.get("live");
    pair[1].send(JSON.stringify({ type: "hello", seq: this.seq, live: live ?? null, hosts: this.hostNames() }));
    if (role === "host") this.broadcast({ type: "hosts", hosts: this.hostNames() });
    return new Response(null, { status: 101, webSocket: pair[0] });
  }

  async webSocketMessage(socket: WebSocket, raw: string | ArrayBuffer) {
    let message: Record<string, unknown>;
    try {
      message = JSON.parse(typeof raw === "string" ? raw : new TextDecoder().decode(raw));
    } catch {
      return;
    }
    const tags = this.ctx.getTags(socket);
    const isHost = tags.includes("host");
    const socketTag = tags.find((tag) => tag.startsWith("sock:")) ?? "";
    const name = (tags.find((tag) => tag.startsWith("name:")) ?? "name:Device").slice(5);
    if (message.type === "live" && isHost) {
      const live = { state: message.state ?? null, host: name, at: Date.now() };
      await this.ctx.storage.put("live", live);
      this.broadcast({ type: "live", live }, "client");
    } else if (message.type === "command" && !isHost) {
      const hosts = this.ctx.getWebSockets("host");
      if (!hosts.length) {
        socket.send(JSON.stringify({ type: "result", id: message.id, ok: false, error: "No church computer is letting Screens Web run it right now. On the computer running the service, turn on Let Screens Web run this Mac in Settings › Remote Control." }));
        return;
      }
      hosts[hosts.length - 1].send(JSON.stringify({ type: "command", id: message.id, name: message.name, args: message.args ?? {}, from: name, reply_to: socketTag.slice(5) }));
    } else if (message.type === "result" && isHost) {
      for (const target of this.ctx.getWebSockets(`sock:${String(message.reply_to ?? "")}`)) {
        target.send(JSON.stringify({ type: "result", id: message.id, ok: message.ok === true, result: message.result ?? null, error: message.error ?? null }));
      }
    } else if (message.type === "ping") {
      socket.send(JSON.stringify({ type: "pong" }));
    }
  }

  async webSocketClose(socket: WebSocket) {
    if (this.ctx.getTags(socket).includes("host")) {
      this.broadcast({ type: "hosts", hosts: this.hostNames(socket) });
    }
  }

  private hostNames(except?: WebSocket): string[] {
    return this.ctx.getWebSockets("host").filter((socket) => socket !== except && socket.readyState === WebSocket.OPEN)
      .map((socket) => (this.ctx.getTags(socket).find((tag) => tag.startsWith("name:")) ?? "name:Computer").slice(5));
  }

  private broadcast(message: object, role?: "host" | "client") {
    const text = JSON.stringify(message);
    for (const socket of this.ctx.getWebSockets(role)) {
      try {
        socket.send(text);
      } catch {
        // A socket that closed mid-send is cleaned up by its close handler.
      }
    }
  }
}

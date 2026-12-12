import { Directory } from "./directory";
import { Workspace } from "./workspace";
import { cleanStorage, deleteWorkspaceMedia, mediaRoute, mediaSummary } from "./media";
import { CLOUD_VERSION, Device, Env, HttpError, json, MIGRATION_TAG, sameSecret, storageKind } from "./shared";
import page from "../web/index.html";
import style from "../web/style.css";
import script from "../build/app.txt";

export { Directory, Workspace };

/// The Screens cloud services. Runs in the church's own Cloudflare account, keeps workspaces in sync between
/// computers and browsers, remembers the church's displays, relays remote control, and serves Screens Web, the browser version.
export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      return HttpError.response(error);
    }
  },
} satisfies ExportedHandler<Env>;

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname;
  const method = request.method;
  const directory = env.DIRECTORY.get(env.DIRECTORY.idFromName("main"));

  // Screens Web, the browser version.
  if (method === "GET" && (path === "/" || path === "/index.html")) return asset(page, "text/html; charset=utf-8");
  if (method === "GET" && path === "/app.css") return asset(style, "text/css; charset=utf-8");
  if (method === "GET" && path === "/app.js") return asset(script, "text/javascript; charset=utf-8");

  if (method === "GET" && path === "/api/version") {
    return json({ name: "Screens Cloud", version: CLOUD_VERSION, migration_tag: MIGRATION_TAG, media: Boolean(env.MEDIA) });
  }

  // A computer that signed in to Cloudflare proves it by knowing the setup key it just wrote to the Worker.
  if (method === "POST" && path === "/api/owners") {
    const key = request.headers.get("x-setup-key") ?? "";
    if (!env.SETUP_KEY || !sameSecret(key, env.SETUP_KEY)) throw new HttpError(403, "This computer is not signed in to the Cloudflare account that owns these services.");
    const body = await readJSON(request);
    return json(await directory.addOwner(String(body.name ?? "")));
  }

  if (method === "POST" && path === "/api/join") {
    const body = await readJSON(request);
    return json(await directory.join(String(body.code ?? ""), String(body.name ?? ""), String(body.kind ?? "")));
  }

  if (!path.startsWith("/api/")) return json({ error: "Not found." }, 404);

  const token = (request.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "") || url.searchParams.get("token") || "";
  const device = token ? await directory.authenticate(token) : null;
  if (!device) throw new HttpError(401, "This device is not joined to the church's cloud setup. Join again with a new code.");

  const parts = path.split("/").filter(Boolean).slice(1).map(decodeURIComponent);
  // Which Cloudflare account this runs in. Behind the device check because account names often hold an email address.
  if (method === "GET" && path === "/api/about") return json({ version: CLOUD_VERSION, account_name: env.ACCOUNT_NAME ?? null, owner: device.owner, can_invite: device.can_invite });
  // Media carries file bytes, not JSON, so it is routed before the body is read.
  if (method === "GET" && parts[0] === "media" && parts.length === 1) return mediaSummary(request, env, directory);
  if (parts[0] === "w" && parts[2] === "media") {
    const id = parts[1] ?? "";
    // A file left by a deleted workspace can still be deleted.
    if (method !== "DELETE" || parts.length !== 4) await requireWorkspace(directory, id);
    const answer = await mediaRoute(request, env, directory, device, id, parts.slice(3));
    // A stored file is news to every other computer, so it arrives there right away.
    if (answer.ok && ((method === "PUT" && parts.length === 4) || parts[6] === "complete")) await announceMedia(env, id);
    return answer;
  }
  const body = method === "GET" || method === "DELETE" ? {} : await readJSON(request);

  switch (`${method} ${parts[0]}`) {
    case "GET me": return json(device);
    case "GET devices": return json(await directory.listDevices());
    case "DELETE devices": await directory.removeDevice(device, parts[1]); return json({ removed: true });
    case "PATCH devices": {
      if (body.name !== undefined) await directory.renameDevice(device, parts[1], String(body.name));
      if (body.can_invite !== undefined) await directory.setCanInvite(device, parts[1], body.can_invite === true);
      return json({ renamed: true });
    }
    case "GET join-codes": return json(await directory.listJoinCodes(device));
    case "POST join-codes": return json(await directory.createJoinCode(device, typeof body.lasts === "string" ? body.lasts : undefined));
    case "DELETE join-codes": await directory.cancelJoinCode(device, parts[1] ?? ""); return json({ cancelled: true });
    case "GET storage":
      if (parts[1] === "pass") {
        // Browsers get images through this service instead, so a pass is never kept in a web page.
        if (device.kind === "browser") throw new HttpError(403, "Only a computer running Screens can use Google Drive directly.");
        const pass = await directory.googlePass();
        return json({ token: pass.token, expires_at: new Date(pass.expires_at).toISOString() });
      }
      return json(await directory.storageState());
    case "POST storage": return json(await storageRoute(env, directory, device, parts[1] ?? "", body));
    case "GET workspaces": return json(await directory.listWorkspaces());
    case "POST workspaces": return json(await directory.createWorkspace(String(body.name ?? "")));
    case "PATCH workspaces": await directory.renameWorkspace(parts[1], String(body.name ?? "")); return json({ renamed: true });
    case "DELETE workspaces": {
      await requireWorkspace(directory, parts[1]);
      await env.WORKSPACE.get(env.WORKSPACE.idFromName(parts[1])).destroy();
      // Files that can't be removed now, such as while Google is signed out, stay listed and can be removed later.
      await deleteWorkspaceMedia(env, directory, parts[1]).catch((error) => console.error(String(error)));
      await directory.deleteWorkspace(parts[1]);
      return json({ deleted: true });
    }
    case "GET computers": return json(await directory.listComputers());
    case "PUT computers": await directory.reportComputer(device, parts[1], String(body.name ?? ""), Array.isArray(body.displays) ? body.displays : []); return json({ saved: true });
    case "PATCH computers": {
      if (parts[2] === "displays") await directory.renameDisplay(parts[1], parts[3], String(body.name ?? ""));
      else await directory.renameComputer(parts[1], String(body.name ?? ""));
      return json({ renamed: true });
    }
    case "DELETE computers": {
      if (parts[2] === "displays") await directory.forgetDisplay(parts[1], parts[3]);
      else await directory.removeComputer(parts[1]);
      return json({ removed: true });
    }
    case "GET w":
    case "POST w":
    case "DELETE w":
      return workspaceRoute(request, env, directory, device, parts, body);
  }
  return json({ error: "Not found." }, 404);
}

/// Choosing, connecting and switching where media is kept.
async function storageRoute(env: Env, directory: DurableObjectStub<Directory>, device: Device, action: string, body: Record<string, unknown>): Promise<unknown> {
  switch (action) {
    case "google": {
      const state = await directory.connectGoogle(device, String(body.refresh_token ?? ""), String(body.client_id ?? ""), body.replace === true);
      await announceEverywhere(env, directory);
      return state;
    }
    case "move": return directory.startMove(device, body.to === null ? null : storageKind(body.to));
    case "finish-move": {
      const state = await directory.finishMove(device);
      await announceEverywhere(env, directory);
      return state;
    }
    case "clean": return (await cleanStorage(env, directory, device, storageKind(body.storage))).json();
  }
  throw new HttpError(404, "Not found.");
}

/// Tells the computers in a workspace that its media changed.
async function announceMedia(env: Env, workspace: string) {
  await env.WORKSPACE.get(env.WORKSPACE.idFromName(workspace)).announce({ type: "media" });
}

async function announceEverywhere(env: Env, directory: DurableObjectStub<Directory>) {
  for (const workspace of (await directory.listWorkspaces()) as { id: string }[]) await announceMedia(env, workspace.id);
}

async function workspaceRoute(request: Request, env: Env, directory: DurableObjectStub<Directory>, device: Device,
                              parts: string[], body: Record<string, unknown>): Promise<Response> {
  const id = parts[1] ?? "";
  await requireWorkspace(directory, id);
  const workspace = env.WORKSPACE.get(env.WORKSPACE.idFromName(id));
  const action = `${request.method} ${parts[2] ?? ""}`;
  switch (action) {
    case "GET changes": return json(await workspace.changes(Number(new URL(request.url).searchParams.get("since") ?? 0) || 0));
    case "POST push": return json(await workspace.push(body.changes as never, device.name));
    case "GET replaced": return json(await workspace.replaced());
    case "DELETE replaced": await workspace.discardReplaced(Number(parts[3])); return json({ discarded: true });
    // Sent by a computer that just put a file in Google Drive.
    case "POST media-stored": await workspace.announce({ type: "media" }); return json({ ok: true });
    case "GET deleted-media": return json(parts[3] ? await directory.deletedMediaDetails(id, parts[3]) : await directory.deletedMedia(id));
    case "POST deleted-media": {
      const media = parts[3] ?? "";
      if (!/^[A-Za-z0-9._-]{1,200}$/.test(media)) throw new HttpError(400, "That media ID is not valid.");
      if (parts[4] === "keep") {
        await directory.keepMedia(id, media);
        await workspace.announce({ type: "media" });
        return json({ kept: true });
      }
      const result = await directory.deleteMedia(device, id, media, body);
      await workspace.announce({ type: "media" });
      return json(result);
    }
    case "DELETE deleted-media": {
      await directory.purgeMedia(device, id, parts[3] ?? "");
      await workspace.announce({ type: "media" });
      return json({ deleted: true });
    }
    case "GET socket": {
      if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") throw new HttpError(426, "Connect with a WebSocket.");
      const role = new URL(request.url).searchParams.get("role");
      if (role === "host" && device.kind !== "mac") throw new HttpError(403, "Only a computer running Screens can let Screens Web run it.");
      const headers = new Headers(request.headers);
      headers.set("x-device-name", device.name);
      return workspace.fetch(new Request(request.url, { headers }));
    }
  }
  return json({ error: "Not found." }, 404);
}

async function requireWorkspace(directory: DurableObjectStub<Directory>, id: string) {
  if (!id || !(await directory.hasWorkspace(id))) throw new HttpError(404, "That workspace no longer exists.");
}

async function readJSON(request: Request): Promise<Record<string, unknown>> {
  try {
    const value = await request.json();
    return value && typeof value === "object" ? (value as Record<string, unknown>) : {};
  } catch {
    throw new HttpError(400, "Send the request as JSON.");
  }
}

function asset(body: string, type: string): Response {
  return new Response(body, {
    headers: {
      "content-type": type,
      "cache-control": "no-cache",
      "x-content-type-options": "nosniff",
      "content-security-policy": "default-src 'self'; connect-src 'self' wss: ws:; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'",
    },
  });
}

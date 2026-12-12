/// Images, videos and audio for workspaces, kept where the owner chose: the hidden app area of their Google Drive, or an R2
/// bucket in their Cloudflare account. With Google Drive, computers send and fetch files directly with a short pass;
/// with Cloudflare, the bytes come through here. Until storage is chosen these routes say media is off.

import type { Directory, StorageState } from "./directory";
import * as google from "./google";
import { Device, Env, HttpError, json, StorageKind, storageKind } from "./shared";

type DirectoryStub = DurableObjectStub<Directory>;

/// Cloudflare's free R2 storage each month, in its own units.
const R2_FREE_BYTES = 10_000_000_000;

interface StoredFile {
  workspace_id: string;
  media_id: string;
  name: string;
  mime_type: string;
  byte_count: number;
  uploaded_at: string;
  uploaded_by?: string;
  /// The file in Google Drive, which a computer needs to fetch it directly.
  drive_id?: string;
}

/// The bucket Screens makes in the church's account. The Mac app binds it to the Worker as MEDIA.
export const MEDIA_BUCKET = "screens-media";

/// Cloudflare's free plan accepts request bodies up to 100 MB, so larger files arrive in parts of this size. R2 needs
/// every part but the last to be the same size and at least 5 MiB.
export const PART_BYTES = 50 * 1024 * 1024;

const objectKey = (workspace: string, media: string) => `w/${workspace}/${media}`;

function cleanMediaID(value: string | undefined): string {
  const id = value ?? "";
  if (!/^[A-Za-z0-9._-]{1,200}$/.test(id)) throw new HttpError(400, "That media ID is not valid.");
  return id;
}

function bucket(env: Env): R2Bucket {
  if (!env.MEDIA) throw new HttpError(409, "Media doesn't have storage yet. Choose it in Settings › Cloud on a Mac signed in to Cloudflare.");
  return env.MEDIA;
}

/// One stored file, as Settings › Cloud lists it.
function describe(object: R2Object): StoredFile {
  const [, workspace = "", media = ""] = object.key.split("/");
  const meta = object.customMetadata ?? {};
  return {
    workspace_id: workspace,
    media_id: media,
    name: meta.name ? decodeURIComponent(meta.name) : media,
    mime_type: object.httpMetadata?.contentType ?? "application/octet-stream",
    byte_count: object.size,
    uploaded_at: object.uploaded.toISOString(),
    uploaded_by: meta.by ? decodeURIComponent(meta.by) : undefined,
  };
}

function describeDrive(file: google.DriveFile): StoredFile {
  return {
    workspace_id: file.appProperties?.workspace ?? "",
    media_id: file.appProperties?.media ?? "",
    name: file.name,
    mime_type: file.mimeType,
    byte_count: Number(file.size ?? 0),
    uploaded_at: file.createdTime ?? "",
    uploaded_by: file.description || undefined,
    drive_id: file.id,
  };
}

/// Runs something in Drive with a pass, fetching a new one if Google ended it early.
async function withDrive<T>(directory: DirectoryStub, work: (token: string) => Promise<T>): Promise<T> {
  try {
    return await work((await directory.googlePass()).token);
  } catch (error) {
    if (!(error instanceof google.SignedOut)) throw error;
    await directory.forgetGooglePass();
    return work((await directory.googlePass()).token);
  }
}

/// The files in Drive, each once. Two computers can upload the same file at the same moment; the first copy counts,
/// and the extras are removed here.
async function listDrive(env: Env, token: string, setup: string): Promise<StoredFile[]> {
  const kept = new Map<string, google.DriveFile>();
  const extras: string[] = [];
  const files = (await google.list(env, token, setup)).sort((a, b) => (a.createdTime ?? "").localeCompare(b.createdTime ?? "") || a.id.localeCompare(b.id));
  for (const file of files) {
    const key = `${file.appProperties?.workspace}/${file.appProperties?.media}`;
    if (kept.has(key)) extras.push(file.id);
    else kept.set(key, file);
  }
  for (const id of extras.slice(0, 10)) await google.remove(env, token, id);
  return [...kept.values()].map(describeDrive);
}

async function listFiles(env: Env, directory: DirectoryStub, storage: StorageState, kind: StorageKind): Promise<StoredFile[]> {
  if (kind === "google_drive") return withDrive(directory, (token) => listDrive(env, token, storage.setup_id));
  return env.MEDIA ? (await listAll(env.MEDIA, "w/")).map(describe) : [];
}

async function listAll(media: R2Bucket, prefix: string): Promise<R2Object[]> {
  const objects: R2Object[] = [];
  let cursor: string | undefined;
  do {
    // include is honored at this compatibility date; older type definitions don't list it.
    const page = await media.list({ prefix, cursor, include: ["customMetadata", "httpMetadata"] } as R2ListOptions);
    objects.push(...page.objects);
    cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return objects;
}

/// GET /api/media: where media is kept, every stored file, what is in Recently Deleted and the space used. While an
/// owner is switching storage, `storage` reads one side and `include_deleted` lists the files Restore may still need.
export async function mediaSummary(request: Request, env: Env, directory: DirectoryStub): Promise<Response> {
  const query = new URL(request.url).searchParams;
  const storage = await directory.storageState();
  const kind = query.has("storage") ? storageKind(query.get("storage")) : storage.kind;
  const summary = { enabled: false, storage, objects: [] as StoredFile[], deleted: [] as object[], total_bytes: 0, part_bytes: PART_BYTES };
  if (!kind) return json(summary);
  const deleted = await directory.deletedMedia();
  // Signed out of Google: say so without a list, so no computer takes the files for missing.
  if (kind === "google_drive" && storage.google_problem) return json({ ...summary, enabled: true, unavailable: google.SIGN_IN_AGAIN, deleted });
  let files: StoredFile[];
  let quota: { used_bytes: number; limit_bytes: number | null } | undefined;
  try {
    files = await listFiles(env, directory, storage, kind);
    if (kind === "google_drive") quota = await withDrive(directory, (token) => google.about(env, token));
  } catch (error) {
    const message = error instanceof Error ? error.message.replace(/^\d{3}\|/, "") : "The storage isn't answering right now.";
    return json({ ...summary, storage: await directory.storageState(), enabled: true, unavailable: message, deleted });
  }
  const total = files.reduce((sum, file) => sum + file.byte_count, 0);
  const gone = new Set(deleted.map((entry) => `${entry.workspace_id}/${entry.media_id}`));
  return json({
    ...summary,
    enabled: true,
    objects: query.has("include_deleted") ? files : files.filter((file) => !gone.has(`${file.workspace_id}/${file.media_id}`)),
    deleted,
    total_bytes: total,
    // Drive's space is shared with the account's mail, Google Photos and other files; R2's free amount is only for this.
    quota: quota ?? { used_bytes: total, limit_bytes: R2_FREE_BYTES },
  });
}

/// Deletes one media file for good, wherever it is kept, including from storage it is being moved to.
export async function deleteStoredMedia(env: Env, storage: StorageState, pass: () => Promise<{ token: string }>, workspace: string, media: string) {
  const kinds = [storage.kind, storage.moving_to];
  if (kinds.includes("cloudflare") && env.MEDIA) await env.MEDIA.delete(objectKey(workspace, media));
  if (kinds.includes("google_drive")) {
    const { token } = await pass();
    for (const file of await google.list(env, token, storage.setup_id, { workspace, media })) await google.remove(env, token, file.id);
  }
}

/// Removes files a deleted workspace kept, as many as one request may. What is left is listed as from a deleted
/// workspace in Settings › Cloud and can be removed there.
export async function deleteWorkspaceMedia(env: Env, directory: DirectoryStub, workspace: string) {
  if (env.MEDIA) {
    const keys = (await listAll(env.MEDIA, `w/${workspace}/`)).map((object) => object.key);
    for (let index = 0; index < keys.length; index += 1000) await env.MEDIA.delete(keys.slice(index, index + 1000));
  }
  const storage = await directory.storageState();
  if ([storage.kind, storage.moving_to].includes("google_drive") && !storage.google_problem) {
    await withDrive(directory, async (token) => {
      for (const file of (await google.list(env, token, storage.setup_id, { workspace })).slice(0, 25)) await google.remove(env, token, file.id);
    });
  }
}

/// Empties storage that is no longer used after a switch, some files at a time because a request on the free plan may
/// make only so many calls. Returns how many are left. Once Google Drive is empty its sign-in is given back.
export async function cleanStorage(env: Env, directory: DirectoryStub, device: Device, kind: StorageKind): Promise<Response> {
  if (!device.owner) throw new HttpError(403, "Only a computer signed in to Cloudflare can empty storage.");
  const storage = await directory.storageState();
  if (!storage.kind || storage.kind === kind || storage.moving_to === kind) throw new HttpError(409, "Those files are in use.");
  if (kind === "cloudflare") {
    if (!env.MEDIA) return json({ remaining: 0 });
    const page = await env.MEDIA.list({ prefix: "w/", limit: 1000 });
    if (page.objects.length) await env.MEDIA.delete(page.objects.map((object) => object.key));
    return json({ remaining: page.truncated ? 1 : 0 });
  }
  if (!storage.google_connected) return json({ remaining: 0 });
  const remaining = await withDrive(directory, async (token) => {
    const files = await google.list(env, token, storage.setup_id);
    for (const file of files.slice(0, 25)) await google.remove(env, token, file.id);
    return Math.max(0, files.length - 25);
  });
  if (!remaining) await directory.disconnectGoogle();
  return json({ remaining });
}

/// /api/w/<workspace>/media/<media id>[/uploads/<upload id>[/<part>|/complete]]
export async function mediaRoute(request: Request, env: Env, directory: DirectoryStub, device: Device, workspace: string, rest: string[]): Promise<Response> {
  const id = cleanMediaID(rest[0]);
  const key = objectKey(workspace, id);
  const method = request.method;
  const query = new URL(request.url).searchParams;
  const storage = await directory.storageState();
  const kind = query.has("storage") ? storageKind(query.get("storage")) : storage.kind;

  if (method === "DELETE" && rest.length === 1) {
    if (!device.owner) throw new HttpError(403, "Only a computer signed in to Cloudflare can delete a file for good.");
    await deleteStoredMedia(env, storage, () => directory.googlePass(), workspace, id);
    return json({ deleted: true });
  }
  if (kind === "google_drive") {
    // Computers fetch from Drive themselves; this is for Screens Web, which never holds a pass.
    if (method !== "GET" || rest.length !== 1) throw new HttpError(409, "Media is kept in Google Drive now. Update Screens on this computer to sync it.");
    return withDrive(directory, async (token) => {
      const file = (await google.list(env, token, storage.setup_id, { workspace, media: id }))[0];
      if (!file) throw new HttpError(404, "That file is not in the cloud.");
      const answer = await google.download(env, token, file.id, request.headers.get("range"));
      const headers = new Headers({ "cache-control": "private, max-age=3600", "accept-ranges": "bytes", "content-type": file.mimeType });
      for (const name of ["content-length", "content-range"]) if (answer.headers.has(name)) headers.set(name, answer.headers.get(name)!);
      return new Response(answer.body, { status: answer.status, headers });
    });
  }
  const media = bucket(env);

  if (rest[1] === "uploads") return uploadRoute(request, media, device, key, rest.slice(2));

  switch (method) {
    case "GET":
    case "HEAD": {
      const object = method === "HEAD" ? await media.head(key) : await media.get(key, { range: request.headers, onlyIf: request.headers });
      if (!object) throw new HttpError(404, "That file is not in the cloud.");
      const headers = new Headers({ "cache-control": "private, max-age=0", "accept-ranges": "bytes", etag: object.httpEtag });
      object.writeHttpMetadata(headers);
      const body = "body" in object ? (object as R2ObjectBody).body : null;
      if (!body) {
        headers.set("content-length", String(object.size));
        return new Response(null, { status: method === "HEAD" ? 200 : 304, headers });
      }
      const range = object.range as { offset?: number; length?: number } | undefined;
      if (range && request.headers.has("range")) {
        const offset = range.offset ?? 0;
        const length = range.length ?? object.size - offset;
        headers.set("content-range", `bytes ${offset}-${offset + length - 1}/${object.size}`);
        headers.set("content-length", String(length));
        return new Response(body, { status: 206, headers });
      }
      headers.set("content-length", String(object.size));
      return new Response(body, { headers });
    }
    case "PUT": {
      const length = Number(request.headers.get("content-length") ?? "");
      if (!request.body || !Number.isFinite(length) || length <= 0) throw new HttpError(411, "Send the file with its length.");
      if (length > PART_BYTES * 2) throw new HttpError(413, "Send files this large in parts.");
      const stored = await media.put(key, request.body, metadata(request, device));
      return json(describe(stored as R2Object));
    }
  }
  return json({ error: "Not found." }, 404);
}

function metadata(request: Request, device: Device): R2PutOptions {
  return {
    httpMetadata: { contentType: request.headers.get("content-type") ?? "application/octet-stream" },
    customMetadata: {
      name: (request.headers.get("x-media-name") ?? "").slice(0, 600),
      by: encodeURIComponent(device.name).slice(0, 300),
    },
  };
}

async function uploadRoute(request: Request, media: R2Bucket, device: Device, key: string, rest: string[]): Promise<Response> {
  const method = request.method;
  if (method === "POST" && rest.length === 0) {
    const upload = await media.createMultipartUpload(key, metadata(request, device));
    return json({ upload_id: upload.uploadId, part_bytes: PART_BYTES });
  }
  const uploadID = rest[0] ?? "";
  if (!uploadID) throw new HttpError(400, "Name the upload.");
  const upload = media.resumeMultipartUpload(key, uploadID);
  if (method === "PUT" && rest[1]) {
    const part = Number(rest[1]);
    if (!Number.isInteger(part) || part < 1 || part > 10000) throw new HttpError(400, "That part number is not valid.");
    if (!request.body) throw new HttpError(411, "Send the part's bytes.");
    const uploaded = await upload.uploadPart(part, request.body);
    return json({ part_number: uploaded.partNumber, etag: uploaded.etag });
  }
  if (method === "POST" && rest[1] === "complete") {
    const body = (await request.json().catch(() => ({}))) as { parts?: { part_number: number; etag: string }[] };
    const parts = (body.parts ?? []).map((part) => ({ partNumber: Number(part.part_number), etag: String(part.etag) }));
    if (parts.length === 0) throw new HttpError(400, "List the uploaded parts.");
    const stored = await upload.complete(parts);
    return json(describe(stored));
  }
  if (method === "DELETE") {
    await upload.abort();
    return json({ aborted: true });
  }
  return json({ error: "Not found." }, 404);
}

/// Photos and videos for workspaces, kept in the church's own R2 bucket once the church has turned on R2 in
/// Cloudflare. Without the bucket the cloud services still sync everything else, and these routes say media is off.

import { Device, Env, HttpError, json } from "./shared";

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
  if (!env.MEDIA) throw new HttpError(409, "Media sync is off. Turn on Cloudflare R2 storage in Settings › Cloud on a Mac signed in to Cloudflare.");
  return env.MEDIA;
}

/// One stored file, as Settings › Cloud lists it.
function describe(object: R2Object) {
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

/// GET /api/media: whether media sync is on, every stored file and the space they use.
export async function mediaSummary(env: Env): Promise<Response> {
  if (!env.MEDIA) return json({ enabled: false, objects: [], total_bytes: 0, part_bytes: PART_BYTES });
  const objects = await listAll(env.MEDIA, "w/");
  return json({
    enabled: true,
    objects: objects.map(describe),
    total_bytes: objects.reduce((sum, object) => sum + object.size, 0),
    part_bytes: PART_BYTES,
  });
}

/// Removes every file a deleted workspace kept.
export async function deleteWorkspaceMedia(env: Env, workspace: string) {
  if (!env.MEDIA) return;
  const keys = (await listAll(env.MEDIA, `w/${workspace}/`)).map((object) => object.key);
  for (let index = 0; index < keys.length; index += 1000) await env.MEDIA.delete(keys.slice(index, index + 1000));
}

/// /api/w/<workspace>/media/<media id>[/uploads/<upload id>[/<part>|/complete]]
export async function mediaRoute(request: Request, env: Env, device: Device, workspace: string, rest: string[]): Promise<Response> {
  const media = bucket(env);
  const id = cleanMediaID(rest[0]);
  const key = objectKey(workspace, id);
  const method = request.method;

  if (rest[1] === "uploads") return uploadRoute(request, media, device, key, rest.slice(2));

  switch (method) {
    case "GET":
    case "HEAD": {
      const object = method === "HEAD" ? await media.head(key) : await media.get(key, { range: request.headers, onlyIf: request.headers });
      if (!object) throw new HttpError(404, "That photo or video is not in the cloud.");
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
    case "DELETE":
      await media.delete(key);
      return json({ deleted: true });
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

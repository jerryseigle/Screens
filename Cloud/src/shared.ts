/// Values and helpers shared by the Worker and its Durable Objects.

/// The version of the cloud services this source builds. Screens compares it with the running copy to offer
/// Update cloud services. Raise it whenever the Worker changes, and keep it equal to CloudServices.bundledVersion
/// in the Mac app.
export const CLOUD_VERSION = 5;

/// The newest Durable Object migration. Raise it, and add a step in the Mac app's upload, when a class is added.
export const MIGRATION_TAG = "v1";

export interface Env {
  DIRECTORY: DurableObjectNamespace<import("./directory").Directory>;
  WORKSPACE: DurableObjectNamespace<import("./workspace").Workspace>;
  /// Written by the Mac app during setup. Only a computer signed in to Cloudflare can know or replace it.
  SETUP_KEY: string;
  /// The church's R2 bucket for media. Bound only after the church turns on R2 in Cloudflare, which
  /// asks for a card even though the first 10 GB are free.
  MEDIA?: R2Bucket;
  /// The name of the Cloudflare account these services run in, written by the Mac at each upload, so every joined
  /// computer can say which account it syncs through. Only joined devices can read it.
  ACCOUNT_NAME?: string;
  /// Where Google's services answer, for local checks against a stand-in. Never set in a real setup.
  GOOGLE_TEST_ORIGIN?: string;
}

/// Where a setup keeps its media.
export type StorageKind = "google_drive" | "cloudflare";

export function storageKind(value: unknown): StorageKind {
  if (value === "google_drive" || value === "cloudflare") return value;
  throw new HttpError(400, "Choose google_drive or cloudflare.");
}

/// How long a deleted media file stays in Recently Deleted before its file is deleted for good.
export const KEEP_DELETED_DAYS = 30;

/// A computer or browser that has joined this church's cloud setup.
export interface Device {
  id: string;
  name: string;
  kind: "mac" | "browser" | "other";
  /// Set up from a Cloudflare sign-in. Owners manage devices, storage and permanent deletion.
  owner: boolean;
  /// An owner let this device invite others.
  can_invite: boolean;
}

/// An error with the HTTP status it should answer with. The status travels inside the message because calls into
/// a Durable Object keep only an error's message.
export class HttpError extends Error {
  constructor(status: number, message: string) {
    super(`${status}|${message}`);
  }

  static response(error: unknown): Response {
    const text = error instanceof Error ? error.message : String(error);
    const match = /^(\d{3})\|([\s\S]*)$/.exec(text);
    if (match) return json({ error: match[2] }, Number(match[1]));
    console.error(text);
    return json({ error: "The Screens cloud services hit a problem. Try again in a moment." }, 500);
  }
}

export function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

export async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function randomToken(bytes = 32): string {
  const values = crypto.getRandomValues(new Uint8Array(bytes));
  return btoa(String.fromCharCode(...values)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/// Compares secrets in constant time so a wrong guess reveals nothing about the right one.
export function sameSecret(a: string, b: string): boolean {
  const left = new TextEncoder().encode(a);
  const right = new TextEncoder().encode(b);
  let difference = left.length ^ right.length;
  for (let index = 0; index < Math.max(left.length, right.length); index++) {
    difference |= (left[index] ?? 0) ^ (right[index] ?? 0);
  }
  return difference === 0;
}

export function cleanName(value: unknown, what: string, limit = 80): string {
  const name = typeof value === "string" ? value.trim() : "";
  if (!name) throw new HttpError(400, `Enter a name for the ${what}.`);
  if (name.length > limit) throw new HttpError(400, `Use a ${what} name of ${limit} characters or fewer.`);
  return name;
}

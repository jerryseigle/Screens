/// Google Drive as the place a setup keeps its media. Screens uses only Drive's hidden app area
/// (appDataFolder), which doesn't show among a person's files and which Google's drive.appdata permission is limited
/// to. The owner's sign-in stays in the Directory; computers get a pass that lasts about an hour.

import { Env, HttpError } from "./shared";

export const SIGN_IN_AGAIN = "Google needs an owner to sign in again before media can sync. Choose Sign In to Google in Settings › Cloud.";
const APP_DATA_SCOPE = "https://www.googleapis.com/auth/drive.appdata";

/// Google no longer accepts the saved sign-in: it was removed in the Google account, or it ended.
export class SignedOut extends HttpError {
  constructor() {
    super(409, SIGN_IN_AGAIN);
  }
}

/// One of Screens' files in Drive. The workspace and media IDs are kept as the file's own properties.
export interface DriveFile {
  id: string;
  name: string;
  mimeType: string;
  size?: string;
  createdTime?: string;
  description?: string;
  appProperties?: Record<string, string>;
}

const tokenOrigin = (env: Env) => env.GOOGLE_TEST_ORIGIN ?? "https://oauth2.googleapis.com";
const driveOrigin = (env: Env) => env.GOOGLE_TEST_ORIGIN ?? "https://www.googleapis.com";

async function reach(url: string, options: RequestInit): Promise<Response> {
  try {
    return await fetch(url, options);
  } catch {
    throw new HttpError(502, "Google Drive isn't answering right now. Screens tries again on its own.");
  }
}

/// Trades the saved sign-in for a pass.
export async function refresh(env: Env, refreshToken: string, clientID: string): Promise<{ token: string; expires_at: number }> {
  const response = await reach(`${tokenOrigin(env)}/token`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: refreshToken, client_id: clientID }).toString(),
  });
  const body = (await response.json().catch(() => ({}))) as { access_token?: string; expires_in?: number; scope?: string; error?: string };
  if (response.ok && body.access_token) {
    if (body.scope && !body.scope.split(" ").includes(APP_DATA_SCOPE)) {
      throw new HttpError(403, "Google didn't give Screens permission to keep its files in Drive. Sign in again and allow it.");
    }
    return { token: body.access_token, expires_at: Date.now() + (Number(body.expires_in) || 3600) * 1000 };
  }
  if (body.error === "invalid_grant") throw new SignedOut();
  throw new HttpError(502, "Google didn't accept the sign-in right now. Screens tries again on its own.");
}

/// Gives the sign-in back to Google. If Google doesn't answer, it can still be removed in the Google account.
export async function revoke(env: Env, refreshToken: string): Promise<void> {
  await fetch(`${tokenOrigin(env)}/revoke`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ token: refreshToken }).toString(),
  }).catch(() => undefined);
}

async function drive(env: Env, token: string, method: string, path: string, headers: Record<string, string> = {}): Promise<Response> {
  return reach(`${driveOrigin(env)}/drive/v3${path}`, { method, headers: { ...headers, authorization: `Bearer ${token}` } });
}

async function problem(response: Response): Promise<HttpError> {
  const body = (await response.json().catch(() => ({}))) as { error?: { message?: string; errors?: { reason?: string }[] } };
  const reason = body.error?.errors?.[0]?.reason ?? "";
  console.error(`Drive answered ${response.status} ${reason}`);
  if (response.status === 401) return new SignedOut();
  if (reason === "insufficientPermissions") return new HttpError(403, "Google didn't give Screens permission to keep its files in Drive. Sign in again and allow it.");
  if (reason === "accessNotConfigured") return new HttpError(502, "Google Drive isn't turned on for this copy of Screens.");
  return new HttpError(502, "Google Drive had a problem. Screens tries again on its own.");
}

/// Whose Drive it is and how full it is. Google leaves out the limit for an account with no limit of its own.
export async function about(env: Env, token: string): Promise<{ account: string; used_bytes: number; limit_bytes: number | null }> {
  const response = await drive(env, token, "GET", "/about?fields=user(emailAddress),storageQuota(limit,usage)");
  if (!response.ok) throw await problem(response);
  const body = (await response.json()) as { user?: { emailAddress?: string }; storageQuota?: { limit?: string; usage?: string } };
  return {
    account: body.user?.emailAddress ?? "",
    used_bytes: Number(body.storageQuota?.usage ?? 0),
    limit_bytes: body.storageQuota?.limit ? Number(body.storageQuota.limit) : null,
  };
}

/// Every file this setup keeps in the hidden area, or only the copies of one media file.
export async function list(env: Env, token: string, setup: string, only?: { workspace: string; media?: string }): Promise<DriveFile[]> {
  const files: DriveFile[] = [];
  const quoted = (value: string) => `'${value.replace(/\\/g, "\\\\").replace(/'/g, "\\'")}'`;
  const terms = ["trashed = false", `appProperties has { key='setup' and value=${quoted(setup)} }`];
  if (only) terms.push(`appProperties has { key='workspace' and value=${quoted(only.workspace)} }`);
  if (only?.media) terms.push(`appProperties has { key='media' and value=${quoted(only.media)} }`);
  let page: string | undefined;
  do {
    const query = new URLSearchParams({
      spaces: "appDataFolder", pageSize: "1000", q: terms.join(" and "),
      fields: "nextPageToken,files(id,name,mimeType,size,createdTime,description,appProperties)",
    });
    if (page) query.set("pageToken", page);
    const response = await drive(env, token, "GET", `/files?${query}`);
    if (!response.ok) throw await problem(response);
    const body = (await response.json()) as { files?: DriveFile[]; nextPageToken?: string };
    files.push(...(body.files ?? []));
    page = body.nextPageToken;
  } while (page);
  return files.filter((file) => file.appProperties?.workspace && file.appProperties?.media);
}

export async function remove(env: Env, token: string, id: string): Promise<void> {
  const response = await drive(env, token, "DELETE", `/files/${encodeURIComponent(id)}`);
  // A file that is already gone is what was asked for.
  if (!response.ok && response.status !== 404) throw await problem(response);
}

/// A file's bytes, or the part a Range header asks for.
export async function download(env: Env, token: string, id: string, range: string | null): Promise<Response> {
  const response = await drive(env, token, "GET", `/files/${encodeURIComponent(id)}?alt=media`, range ? { range } : {});
  if (!response.ok) throw await problem(response);
  return response;
}

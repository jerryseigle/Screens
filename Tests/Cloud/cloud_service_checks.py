"""Checks the Screens cloud services running on this computer: choosing storage, Google Drive, invites, Recently
Deleted and switching storage. Run with Scripts/check-cloud-service.sh, which starts everything it needs. The first
part runs before Cloudflare storage exists, as in a new setup, and the second after the Mac app has added it."""
import json
import sys
import urllib.error
import urllib.request

CLOUD, GOOGLE, PART, SAVED = sys.argv[1:5]


def call(method, path, token=None, body=None, raw=None, headers=None, origin=CLOUD):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    request = urllib.request.Request(origin + path, data=data, method=method, headers={**({"authorization": f"Bearer {token}"} if token else {}), **(headers or {})})
    try:
        with urllib.request.urlopen(request) as response:
            answer = response.read()
            return response.status, json.loads(answer) if "json" in (response.headers.get("content-type") or "") else answer
    except urllib.error.HTTPError as error:
        answer = error.read()
        # Cloudflare's local server drops the next connection after refusing a file without reading it, and says to retry.
        if error.code == 503 and b"Please try sending the request again" in answer:
            return call(method, path, token, body, raw, headers, origin)
        return error.code, json.loads(answer) if answer.startswith(b"{") else answer


def expect(result, status, what):
    assert result[0] == status, f"{what}: expected {status}, got {result}"
    return result[1]


def upload_to_drive(workspace, media, data, setup=None):
    """What a Mac does: ask for a pass, then send the file straight to Drive."""
    pass_ = expect(call("GET", "/api/storage/pass", mac), 200, "a pass")["token"]
    setup = setup or expect(call("GET", "/api/storage", mac), 200, "storage")["setup_id"]
    about = {"name": f"{media}.jpg", "parents": ["appDataFolder"], "mimeType": "image/jpeg", "description": "Booth Mac", "appProperties": {"setup": setup, "workspace": workspace, "media": media}}
    request = urllib.request.Request(GOOGLE + "/upload/drive/v3/files?uploadType=resumable", data=json.dumps(about).encode(), method="POST",
                                     headers={"authorization": f"Bearer {pass_}", "x-upload-content-length": str(len(data))})
    session = urllib.request.urlopen(request).headers["location"]
    urllib.request.urlopen(urllib.request.Request(session, data=data, method="PUT")).read()
    expect(call("POST", f"/api/w/{workspace}/media-stored", mac, {}), 200, "telling the others")


def media_ids(token, query=""):
    return sorted(entry["media_id"] for entry in expect(call("GET", "/api/media" + query, token), 200, "the list")["objects"])


if PART == "new-setup":
    # A new setup needs storage before workspaces and invites.
    owner = expect(call("POST", "/api/owners", body={"name": "Home Mac"}, headers={"x-setup-key": "local-key"}), 200, "an owner joins")["token"]
    storage = expect(call("GET", "/api/storage", owner), 200, "storage")
    assert storage["required"] and storage["kind"] is None, storage
    expect(call("POST", "/api/workspaces", owner, {"name": "Sunday"}), 409, "a workspace waits for storage")
    expect(call("POST", "/api/join-codes", owner, {}), 409, "an invite waits for storage")
    assert expect(call("GET", "/api/media", owner), 200, "media is off")["enabled"] is False
    expect(call("POST", "/api/storage/google", owner, {"refresh_token": "bad", "client_id": "screens"}), 409, "a bad Google sign-in")
    storage = expect(call("POST", "/api/storage/google", owner, {"refresh_token": "good-1", "client_id": "screens"}), 200, "Google connects")
    assert storage["kind"] == "google_drive" and storage["google_account"] == "owner@example.com", storage
    assert "good-1" not in json.dumps(storage), "The Google sign-in never comes back."

    # Invites: lengths, who may make them, cancelling, and each works once.
    workspace = expect(call("POST", "/api/workspaces", owner, {"name": "Sunday"}), 200, "a workspace")["id"]
    short = expect(call("POST", "/api/join-codes", owner, {}), 200, "a short invite")["code"]
    assert len(short) == 7, short
    mac_join = expect(call("POST", "/api/join", body={"code": short, "name": "Booth Mac", "kind": "mac"}), 200, "joining")
    mac, mac_id = mac_join["token"], mac_join["device"]["id"]
    expect(call("POST", "/api/join", body={"code": short, "name": "Again", "kind": "mac"}), 403, "a used invite")
    expect(call("POST", "/api/join-codes", mac, {"lasts": "7_days"}), 403, "inviting without permission")
    expect(call("PATCH", f"/api/devices/{mac_id}", mac, {"can_invite": True}), 403, "giving itself permission")
    expect(call("PATCH", f"/api/devices/{mac_id}", owner, {"can_invite": True}), 200, "permission to invite")
    long = expect(call("POST", "/api/join-codes", mac, {"lasts": "7_days"}), 200, "a week's invite")["code"]
    assert len(long) == 23, long
    assert [entry["code"] for entry in expect(call("GET", "/api/join-codes", mac), 200, "its invites")] == [long]
    browser = expect(call("POST", "/api/join", body={"code": long.lower(), "name": "Browser", "kind": "browser"}), 200, "joining with a long code")["token"]
    day = expect(call("POST", "/api/join-codes", owner, {"lasts": "1_day"}), 200, "a day's invite")["code"]
    expect(call("DELETE", f"/api/join-codes/{day}", mac), 403, "cancelling someone else's invite")
    expect(call("DELETE", f"/api/join-codes/{day}", owner), 200, "cancelling an invite")
    expect(call("POST", "/api/join", body={"code": day, "name": "Late", "kind": "mac"}), 403, "a cancelled invite")

    # An invited computer stores files; a browser reads them but never holds a pass.
    expect(call("GET", "/api/storage/pass", browser), 403, "a browser asking for a pass")
    expect(call("GET", "/api/storage/pass"), 401, "a stranger asking for a pass")
    upload_to_drive(workspace, "photo-one", b"one" * 100)
    upload_to_drive(workspace, "photo-one", b"one" * 100)
    upload_to_drive(workspace, "photo-two", b"two" * 100)
    upload_to_drive(workspace, "someone-elses", b"x" * 100, setup="another-setup")
    assert media_ids(owner) == ["photo-one", "photo-two"], "Each photo is listed once."
    assert expect(call("POST", "/control", body={}, origin=GOOGLE), 200, "Google's files")["files"] == 3, "The extra copy is removed."
    summary = expect(call("GET", "/api/media", mac), 200, "the space used")
    assert summary["quota"] == {"account": "owner@example.com", "used_bytes": 700, "limit_bytes": 15_000_000_000}, summary["quota"]
    assert expect(call("GET", f"/api/w/{workspace}/media/photo-one", browser), 200, "a photo in the browser") == b"one" * 100
    expect(call("PUT", f"/api/w/{workspace}/media/photo-x", mac, raw=b"x"), 409, "an older Screens sending to Cloudflare")

    # Recently Deleted: gone from the list for everyone, can come back, and only an owner deletes for good.
    details = {"name": "One", "mime_type": "image/jpeg", "byte_count": 300, "restore": "{\"uses\":[]}"}
    expect(call("POST", f"/api/w/{workspace}/deleted-media/photo-one", mac, details), 200, "deleting")
    assert media_ids(owner) == ["photo-two"]
    row = expect(call("GET", f"/api/w/{workspace}/deleted-media", owner), 200, "Recently Deleted")[0]
    assert row["media_id"] == "photo-one" and row["deleted_by"] == "Booth Mac" and not row["purged"], row
    assert expect(call("GET", f"/api/w/{workspace}/deleted-media/photo-one", owner), 200, "its slides")["restore"] == details["restore"]
    expect(call("POST", f"/api/w/{workspace}/deleted-media/photo-one/keep", owner, {}), 200, "restoring")
    assert media_ids(mac) == ["photo-one", "photo-two"]
    expect(call("POST", f"/api/w/{workspace}/deleted-media/photo-one", mac, details), 200, "deleting again")
    expect(call("DELETE", f"/api/w/{workspace}/deleted-media/photo-one", mac), 403, "an invited computer deleting for good")
    expect(call("DELETE", f"/api/w/{workspace}/deleted-media/photo-one", owner), 200, "Delete Now")
    assert expect(call("GET", f"/api/w/{workspace}/deleted-media", mac), 200, "what stays")[0]["purged"], "A deleted file stays remembered."
    expect(call("GET", f"/api/w/{workspace}/deleted-media/photo-one", owner), 410, "restoring what is gone")
    assert expect(call("POST", "/control", body={}, origin=GOOGLE), 200, "Google's files")["files"] == 2

    # A sign-in that ended says so, without making the files look missing. Signing in again fixes it.
    call("POST", "/control", body={"signed_out": True}, origin=GOOGLE)
    assert "sign in again" in expect(call("GET", "/api/media", mac), 200, "signed out")["unavailable"]
    assert expect(call("GET", "/api/storage", mac), 200, "storage")["google_problem"] == "signed_out"
    call("POST", "/control", body={"signed_out": False, "account": "other@example.com"}, origin=GOOGLE)
    expect(call("POST", "/api/storage/google", owner, {"refresh_token": "good-2", "client_id": "screens"}), 409, "a different Google account")
    call("POST", "/control", body={"account": "owner@example.com"}, origin=GOOGLE)
    expect(call("POST", "/api/storage/google", mac, {"refresh_token": "good-2", "client_id": "screens"}), 403, "an invited computer choosing storage")
    expect(call("POST", "/api/storage/google", owner, {"refresh_token": "good-2", "client_id": "screens"}), 200, "signing in again")
    assert media_ids(mac) == ["photo-two"]
    expect(call("POST", "/api/storage/move", owner, {"to": "cloudflare"}), 409, "switching before Cloudflare storage is on")
    json.dump({"owner": owner, "mac": mac, "mac_id": mac_id, "browser": browser, "workspace": workspace}, open(SAVED, "w"))
else:
    saved = json.load(open(SAVED))
    owner, mac, mac_id, browser, workspace = (saved[key] for key in ("owner", "mac", "mac_id", "browser", "workspace"))
    assert media_ids(mac) == ["photo-two"], "Adding Cloudflare storage changes nothing until an owner switches."

    # Switching to Cloudflare: nothing changes until every file is across, then the old copies and the sign-in go.
    expect(call("POST", "/api/storage/move", mac, {"to": "cloudflare"}), 403, "an invited computer switching storage")
    expect(call("POST", "/api/storage/clean", owner, {"storage": "google_drive"}), 409, "emptying storage in use")
    expect(call("POST", "/api/storage/move", owner, {"to": "cloudflare"}), 200, "starting to switch")
    photo = expect(call("GET", f"/api/w/{workspace}/media/photo-two", owner), 200, "reading the old copy")
    expect(call("PUT", f"/api/w/{workspace}/media/photo-two?storage=cloudflare", owner, raw=photo, headers={"content-type": "image/jpeg", "x-media-name": "Two"}), 200, "writing the new copy")
    assert media_ids(owner, "?storage=cloudflare&include_deleted=1") == ["photo-two"]
    assert expect(call("POST", "/api/storage/finish-move", owner, {}), 200, "finishing")["kind"] == "cloudflare"
    assert expect(call("POST", "/api/storage/clean", owner, {"storage": "google_drive"}), 200, "emptying the old storage")["remaining"] == 0
    assert expect(call("GET", f"/api/w/{workspace}/media/photo-two", browser), 200, "the photo after switching") == b"two" * 100
    google = expect(call("POST", "/control", body={}, origin=GOOGLE), 200, "Google's files")
    assert google["files"] == 1 and google["revoked"], google
    assert not expect(call("GET", "/api/storage", owner), 200, "storage")["google_connected"]

    # A removed computer gets nothing more.
    expect(call("DELETE", f"/api/devices/{mac_id}", owner), 200, "removing a computer")
    expect(call("GET", "/api/media", mac), 401, "a removed computer")
    print("Verified the cloud services: storage first, Google Drive, invites, Recently Deleted, signing in again and switching storage.")

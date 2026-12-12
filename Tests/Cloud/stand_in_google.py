"""A small stand-in for Google's sign-in and Drive, for checking the cloud services on this computer.

It keeps files in memory and answers only what Screens asks: passes, the account and its space, and listing, reading,
uploading and deleting files in the hidden app area. Nothing here talks to Google.
"""
import json
import re
import sys
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

files: dict[str, dict] = {}
uploads: dict[str, dict] = {}
state = {"signed_out": False, "account": "owner@example.com", "limit": 15_000_000_000, "revoked": False, "full": False}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def body(self) -> bytes:
        return self.rfile.read(int(self.headers.get("content-length") or 0))

    def answer(self, status, value=None, headers=None, raw=b""):
        data = json.dumps(value).encode() if value is not None else raw
        self.send_response(status)
        for name, text in (headers or {}).items():
            self.send_header(name, text)
        if value is not None:
            self.send_header("content-type", "application/json")
        if status != 204:
            self.send_header("content-length", str(len(data)))
        self.end_headers()
        if status != 204:
            self.wfile.write(data)

    def allowed(self) -> bool:
        if self.headers.get("authorization") == "Bearer pass" and not state["signed_out"]:
            return True
        self.answer(401, {"error": {"code": 401}})
        return False

    def do_POST(self):
        url = urlparse(self.path)
        body = self.body()
        if url.path == "/token":
            form = parse_qs(body.decode())
            if state["signed_out"] or not form["refresh_token"][0].startswith("good"):
                return self.answer(400, {"error": "invalid_grant"})
            return self.answer(200, {"access_token": "pass", "expires_in": 3600, "scope": "https://www.googleapis.com/auth/drive.appdata"})
        if url.path == "/revoke":
            state["revoked"] = True
            return self.answer(200, {})
        if url.path == "/control":
            state.update(json.loads(body))
            return self.answer(200, {**state, "files": len(files)})
        if url.path == "/upload/drive/v3/files" and self.allowed():
            if state["full"]:
                return self.answer(403, {"error": {"code": 403, "errors": [{"reason": "storageQuotaExceeded"}]}})
            key = uuid.uuid4().hex
            uploads[key] = {"about": json.loads(body), "bytes": b"", "total": int(self.headers["x-upload-content-length"])}
            return self.answer(200, {}, {"location": f"http://{self.headers['host']}/upload/session/{key}"})
        if url.path != "/upload/drive/v3/files":
            self.answer(404, {})

    def do_PUT(self):
        key = self.path.rsplit("/", 1)[-1]
        upload = uploads.get(key)
        body = self.body()
        if not upload:
            return self.answer(404, {})
        upload["bytes"] += body
        if len(upload["bytes"]) < upload["total"]:
            have = {"range": f"bytes=0-{len(upload['bytes']) - 1}"} if upload["bytes"] else {}
            return self.answer(308, headers=have)
        identifier = uuid.uuid4().hex
        files[identifier] = {"id": identifier, "createdTime": f"2026-12-12T00:00:{len(files):02d}Z", "size": str(upload["total"]),
                             "bytes": upload["bytes"], **upload["about"]}
        del uploads[key]
        self.answer(200, {"id": identifier})

    def do_GET(self):
        url = urlparse(self.path)
        if not self.allowed():
            return
        if url.path == "/drive/v3/about":
            used = sum(len(file["bytes"]) for file in files.values())
            return self.answer(200, {"user": {"emailAddress": state["account"]}, "storageQuota": {"limit": str(state["limit"]), "usage": str(used)}})
        if url.path == "/drive/v3/files":
            query = parse_qs(url.query)
            assert query["spaces"] == ["appDataFolder"]
            wanted = dict(re.findall(r"key='(\w+)' and value='([^']*)'", query["q"][0]))
            found = [{k: v for k, v in file.items() if k != "bytes"} for file in files.values()
                     if all(file["appProperties"].get(k) == v for k, v in wanted.items())]
            return self.answer(200, {"files": found})
        file = files.get(url.path.rsplit("/", 1)[-1])
        if not file:
            return self.answer(404, {})
        self.answer(200, headers={"content-type": file["mimeType"]}, raw=file["bytes"])

    def do_DELETE(self):
        if self.allowed():
            self.answer(204 if files.pop(self.path.rsplit("/", 1)[-1], None) else 404, None)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()

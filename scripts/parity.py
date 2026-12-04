#!/usr/bin/env python3
"""Go-vs-Rails contract check: runs the same ~140 requests against a running
govite backend and a running Rails backend, then diffs status codes, error
codes, messageInd, envelope shapes (keys and value types, not values) and the
content-type / content-disposition headers.

    scripts/parity.py http://localhost:3001/api/v1 http://localhost:3000/api/v1

Both servers must be seeded with the same super admin (PARITY_EMAIL /
PARITY_PASSWORD, default SUPER_ADMIN_EMAIL / SUPER_ADMIN_PASSWORD, then
admin@app.local / ChangeMe123!) who does not need 2FA, and should run with high
THROTTLE_LIMIT / LOGIN_THROTTLE_LIMIT. The run creates users, roles, settings,
announcements and files on both sides: point them at throwaway databases and
reset both before re-running (list ordering depends on existing rows).

Known, accepted differences: `system status` differs when only one side has
REDIS_URL. Exit status 1 when anything else differs. Stdlib only.
"""
import json, os, sys, time, uuid, urllib.request, urllib.error, http.cookiejar, struct, zlib

GO, RAILS = sys.argv[1], sys.argv[2]
EMAIL = os.environ.get("PARITY_EMAIL") or os.environ.get("SUPER_ADMIN_EMAIL") or "admin@app.local"
PASSWORD = os.environ.get("PARITY_PASSWORD") or os.environ.get("SUPER_ADMIN_PASSWORD") or "ChangeMe123!"
STAMP = str(int(time.time()))


def png():
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    raw = b"\x00\x00\x00\x00"
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


def sub(v, vars):
    if isinstance(v, str) and v.startswith("{") and v.endswith("}") and v[1:-1] in vars:
        return vars[v[1:-1]]
    if isinstance(v, dict):
        return {k: sub(x, vars) for k, x in v.items()}
    if isinstance(v, list):
        return [sub(x, vars) for x in v]
    return v


class Client:
    def __init__(self, base):
        self.base = base
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(self.jar))
        self.token = None
        self.vars = {}

    def req(self, method, path, body=None, headers=None, files=None, auth=True, raw=False):
        path = path.format(**self.vars)
        if isinstance(body, (dict, list)):
            body = sub(body, self.vars)
        h = dict(headers or {})
        data = None
        if files is not None:
            boundary = "----parity" + uuid.uuid4().hex
            parts = []
            for name, (filename, content, ctype) in files.items():
                parts.append(f"--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"; filename=\"{filename}\"\r\nContent-Type: {ctype}\r\n\r\n".encode() + content + b"\r\n")
            data = b"".join(parts) + f"--{boundary}--\r\n".encode()
            h["Content-Type"] = f"multipart/form-data; boundary={boundary}"
        elif body is not None:
            data = (body if isinstance(body, (bytes, str)) else json.dumps(body))
            data = data.encode() if isinstance(data, str) else data
            h["Content-Type"] = "application/json"
        if auth and self.token:
            h["Authorization"] = "Bearer " + self.token
        r = urllib.request.Request(self.base + path, data=data, method=method, headers=h)
        try:
            res = self.opener.open(r)
        except urllib.error.HTTPError as e:
            res = e
        payload = res.read()
        out = {"status": res.status, "headers": {k.lower(): v for k, v in res.headers.items()}}
        try:
            out["json"] = json.loads(payload) if payload else None
        except Exception:
            out["json"] = None
            out["text"] = payload[:200]
        return out


def shape(v):
    if isinstance(v, dict):
        return {k: shape(x) for k, x in sorted(v.items()) if k not in ("timeStamp",)}
    if isinstance(v, list):
        return [shape(v[0])] if v else []
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, (int, float)):
        return "num"
    if v is None:
        return None
    return "str"


def summary(r, keep_values=()):
    j = r["json"]
    s = {"status": r["status"]}
    if isinstance(j, dict):
        if "error" in j:
            s["error"] = j["error"].get("code")
            s["message"] = j["status"]["message"]
            s["messageInd"] = j["status"]["messageInd"]
        s["shape"] = shape({k: v for k, v in j.items() if k != "error"})
        for k in keep_values:
            s[k] = j.get("data", {}).get(k) if isinstance(j.get("data"), dict) else None
    else:
        s["ctype"] = r["headers"].get("content-type", "").split(";")[0]
    return s


steps = []


def step(name, fn, keep=()):
    steps.append((name, fn, keep))


def login(c, mobile=False):
    h = {"X-Client": "mobile"} if mobile else {}
    r = c.req("POST", "/auth/login", {"email": EMAIL, "password": PASSWORD}, headers=h, auth=False)
    if r["status"] == 201:
        c.token = r["json"]["data"]["accessToken"]
    return r


def save(key, path):
    def f(c, r):
        d = r["json"]
        for p in path:
            d = d[p] if not isinstance(d, list) else d[p]
        c.vars[key] = d
        return r
    return f


def do(method, path, body=None, after=None, **kw):
    def f(c):
        r = c.req(method, path, body, **kw)
        if after and r["status"] < 300:
            after(c, r)
        return r
    return f


step("health", do("GET", "/health"))
step("health live", do("GET", "/health/live"))
step("health ready", do("GET", "/health/ready"))
step("metrics", do("GET", "/metrics"))
step("settings public", do("GET", "/settings/public"))
step("unknown route", do("GET", "/nope"))
step("login validation", do("POST", "/auth/login", {"email": "x", "password": "1"}))
step("login bad json", do("POST", "/auth/login", "{bad"))
step("login wrong", do("POST", "/auth/login", {"email": EMAIL, "password": "WrongPass123"}))
step("me unauth", do("GET", "/auth/me", auth=False))
step("login", lambda c: login(c))
step("me", do("GET", "/auth/me"))
step("refresh", do("POST", "/auth/refresh"))
step("refresh mobile missing", do("POST", "/auth/refresh", headers={"X-Client": "mobile"}))
step("refresh mobile bad", do("POST", "/auth/refresh", {"refreshToken": "nope"}, headers={"X-Client": "mobile"}))
step("forgot", do("POST", "/auth/forgot-password", {"email": "nobody@x.io"}))
step("forgot mobile", do("POST", "/auth/forgot-password", {"email": EMAIL, "channel": "mobile"}))
step("reset invalid", do("POST", "/auth/reset-password", {"channel": "web", "token": "x" * 40, "newPassword": "Abcdefgh1"}))
step("reset missing fields", do("POST", "/auth/reset-password", {"channel": "mobile", "newPassword": "Abcdefgh1"}))
step("accept invite invalid", do("POST", "/auth/accept-invite", {"token": "x" * 40, "fullName": "A", "password": "Abcdefgh1"}))
step("verify email invalid", do("POST", "/auth/verify-email", {"token": "x" * 40}))
step("2fa verify invalid", do("POST", "/auth/2fa/verify", {"challengeToken": "x" * 40, "code": "123456"}))
step("2fa backup invalid", do("POST", "/auth/2fa/verify-backup", {"challengeToken": "x" * 40, "backupCode": "1"}))

step("permissions", do("GET", "/permissions"), keep=("resources", "actions", "scopes"))
step("roles list", do("GET", "/roles?page=1&limit=5", after=save("superRole", ["data", 0, "id"])))
step("role get", do("GET", "/roles/{superRole}"))
step("role bad id", do("GET", "/roles/abc"))
step("role missing", do("GET", "/roles/019a0000-0000-7000-8000-00000000ffff"))
step("role create", do("POST", "/roles", {"name": "Editor " + STAMP, "description": "d", "requireTwoFactor": False}, after=save("role", ["data", "id"])))
step("role create dup", do("POST", "/roles", {"name": "Editor " + STAMP}))
step("role create invalid", do("POST", "/roles", {"name": ""}))
step("role patch", do("PATCH", "/roles/{role}", {"description": "changed"}))
step("role perms", do("PUT", "/roles/{role}/permissions", {"permissions": [{"resource": "users", "action": "manage", "scope": "all"}, {"resource": "audit", "action": "view", "scope": "self"}]}))
step("role perms invalid", do("PUT", "/roles/{role}/permissions", {"permissions": [{"resource": "users", "action": "fly", "scope": "all"}]}))
step("role perms empty", do("PUT", "/roles/{role}/permissions", {"permissions": []}))
step("system role rename", do("PATCH", "/roles/{superRole}", {"name": "X"}))
step("system role delete", do("DELETE", "/roles/{superRole}"))
step("system role perms", do("PUT", "/roles/{superRole}/permissions", {"permissions": []}))

step("users list", do("GET", "/users?page=1&limit=5"))
step("users sorted", do("GET", "/users?sort=email&order=asc&isActive=true"))
step("users bad sort", do("GET", "/users?sort=nope"))
step("users bad limit", do("GET", "/users?limit=500"))
step("user create", do("POST", "/users", {"email": f"p{STAMP}@test.io", "fullName": "Parity User", "roleId": "{role}", "password": "Abcdefgh1"}, after=save("user", ["data", "id"])))
step("user create invite", do("POST", "/users", {"email": f"i{STAMP}@test.io", "fullName": "Invited", "roleId": "{role}"}, after=save("invited", ["data", "id"])))
step("user create dup", do("POST", "/users", {"email": f"p{STAMP}@test.io", "fullName": "Parity User", "roleId": "{role}"}))
step("user create bad role", do("POST", "/users", {"email": f"q{STAMP}@test.io", "fullName": "Q", "roleId": "019a0000-0000-7000-8000-00000000ffff"}))
step("user create invalid", do("POST", "/users", {"email": "bad", "fullName": "", "roleId": "x"}))
step("user get", do("GET", "/users/{user}"))
step("user get missing", do("GET", "/users/019a0000-0000-7000-8000-00000000ffff"))
step("user patch", do("PATCH", "/users/{user}", {"fullName": "Renamed", "isActive": True}))
step("user patch self deactivate", lambda c: c.req("PATCH", "/users/" + c.vars["me"], {"isActive": False}) if "me" in c.vars else None)
step("user invite active", do("POST", "/users/{user}/invite"))
step("user invite invited", do("POST", "/users/{invited}/invite"))
step("user reset password", do("POST", "/users/{user}/reset-password", {"password": "Newpass123"}))
step("user delete", do("DELETE", "/users/{user}"))
step("user delete again", do("DELETE", "/users/{user}"))
step("user patch deleted", do("PATCH", "/users/{user}", {"fullName": "X"}))
step("user restore", do("POST", "/users/{user}/restore"))
step("user restore again", do("POST", "/users/{user}/restore"))
step("users bulk", do("POST", "/users/bulk", {"ids": ["{user}", "019a0000-0000-7000-8000-00000000ffff"], "action": "deactivate"}))
step("users bulk invalid", do("POST", "/users/bulk", {"ids": [], "action": "x"}))
step("users export csv", do("GET", "/users/export"))
step("users export xlsx", do("GET", "/users/export?format=xlsx"))
step("users import template", do("GET", "/users/import-template"))
csv = f"email,fullName,role\nim{STAMP}@test.io,Imported,Editor {STAMP}\nbad,,nope\n".encode()
step("users import preview", do("POST", "/users/import/preview", files={"file": ("u.csv", csv, "text/csv")}))
step("users import preview bad header", do("POST", "/users/import/preview", files={"file": ("u.csv", b"a,b\n1,2\n", "text/csv")}))
step("users import preview empty", do("POST", "/users/import/preview", files={"file": ("u.csv", b"", "text/csv")}))
step("users import", do("POST", "/users/import", files={"file": ("u.csv", csv, "text/csv")}))
step("role delete in use", do("DELETE", "/roles/{role}"))

step("audit list", do("GET", "/audit?page=1&limit=5&action=user"))
step("audit filters", do("GET", "/audit?userId={user}&from=2020-01-01&to=2030-01-01"))
step("audit bad date", do("GET", "/audit?from=yesterday"))
step("audit export", do("GET", "/audit/export"))

step("settings get", do("GET", "/settings"))
step("settings put", do("PUT", "/settings", {"appName": " Parity ", "currency": "usd", "tagline": "", "supportEmail": "help@x.io", "maintenanceRetentionDays": 30, "pushNotificationsEnabled": True, "timezone": "Asia/Jakarta"}), keep=("appName", "currency", "tagline"))
step("settings put invalid", do("PUT", "/settings", {"appName": "", "currency": "us", "maintenanceRetentionDays": 1, "timezone": "x"}))
step("settings image none", do("POST", "/settings/image", files={"other": ("a.txt", b"x", "text/plain")}))
step("settings image bad", do("POST", "/settings/image", files={"image": ("a.svg", b"<svg/>", "image/svg+xml")}))
step("settings image", do("POST", "/settings/image", files={"image": ("a.png", png(), "image/png")}))
step("settings reset", do("PUT", "/settings", {}))

step("ann create", do("POST", "/announcements", {"title": "Hello", "content": "World " * 40}, after=save("ann", ["data", "id"])))
step("ann create draft", do("POST", "/announcements", {"title": "Draft", "content": "x", "status": "draft", "isPinned": True}, after=save("draft", ["data", "id"])))
step("ann create invalid", do("POST", "/announcements", {"title": "", "content": "x", "imageUrl": "notaurl", "status": "x"}))
step("ann list", do("GET", "/announcements?page=1&limit=5"))
step("ann manage", do("GET", "/announcements/manage?status=draft"))
step("ann get", do("GET", "/announcements/{ann}"))
step("ann get draft public", do("GET", "/announcements/{draft}"))
step("ann manage get draft", do("GET", "/announcements/manage/{draft}"))
step("ann patch empty", do("PATCH", "/announcements/{draft}", {}))
step("ann patch publish", do("PATCH", "/announcements/{draft}", {"status": "published", "imageUrl": None}))
step("ann image", do("POST", "/announcements/image", files={"image": ("a.png", png(), "image/png")}))
step("ann delete", do("DELETE", "/announcements/{ann}"))
step("ann delete missing", do("DELETE", "/announcements/{ann}"))

step("wait for jobs", lambda c: time.sleep(1))  # announcement fan-out is async on both sides
step("notifications", do("GET", "/notifications?page=1&limit=5"))
step("notifications unread", do("GET", "/notifications?unreadOnly=true"))
step("notification read missing", do("POST", "/notifications/019a0000-0000-7000-8000-00000000ffff/read"))
step("notifications read all", do("POST", "/notifications/read-all"))
step("device register", do("POST", "/notifications/devices", {"deviceId": "d1", "token": "t-" + STAMP, "device": {"os": "ios"}}))
step("device register invalid", do("POST", "/notifications/devices", {"deviceId": "", "token": ""}))
step("device delete", do("DELETE", "/notifications/devices/d1"))

step("prefs get", do("GET", "/account/notifications/preferences"))
step("prefs patch", do("PATCH", "/account/notifications/preferences", {"pushEnabled": True}))
step("prefs patch invalid", do("PATCH", "/account/notifications/preferences", {}))
step("profile patch", do("PATCH", "/account/profile", {"fullName": " Super Admin "}))
step("2fa status", do("GET", "/account/two-factor"))
step("2fa setup", do("POST", "/account/two-factor/setup"))
step("2fa enable bad", do("POST", "/account/two-factor/enable", {"code": "000000"}))
step("2fa backup not enabled", do("POST", "/account/two-factor/backup-codes", {"currentPassword": PASSWORD}))
step("2fa backup wrong pw", do("POST", "/account/two-factor/backup-codes", {"currentPassword": "nope"}))
step("2fa reset", do("POST", "/account/two-factor/reset", {"currentPassword": PASSWORD}))
step("sessions", do("GET", "/account/sessions"))
step("session revoke missing", do("DELETE", "/account/sessions/019a0000-0000-7000-8000-00000000ffff"))
step("password wrong", do("POST", "/account/password", {"currentPassword": "nope", "newPassword": "Abcdefgh1"}))
step("verify email send", do("POST", "/account/verify-email"))
step("avatar none", do("POST", "/account/avatar", files={"x": ("a", b"x", "text/plain")}))
step("avatar", do("POST", "/account/avatar", files={"file": ("a.png", png(), "image/png")}))
step("me after avatar", do("GET", "/auth/me"))

step("attachments", do("GET", "/attachments"))
step("attachment upload", do("POST", "/attachments", files={"file": ("r é.pdf", b"%PDF-1.4 x", "application/pdf")}, after=save("att", ["data", "id"])))
step("attachment upload empty", do("POST", "/attachments", files={"file": ("e.txt", b"", "text/plain")}))
step("attachments after", do("GET", "/attachments"))
step("attachment delete", do("DELETE", "/attachments/{att}"))
step("attachment delete missing", do("DELETE", "/attachments/{att}"))

step("midtrans invalid", do("POST", "/webhooks/midtrans", {"order_id": 1}))
step("midtrans disabled", do("POST", "/webhooks/midtrans", {"order_id": "o1", "status_code": "200", "gross_amount": "10.00", "signature_key": "a" * 128}))
step("webhook events", do("GET", "/webhooks/events?status=failed"))
step("webhook replay missing", do("POST", "/webhooks/events/019a0000-0000-7000-8000-00000000ffff/replay"))

step("api keys", do("GET", "/api-keys"))
step("api key create", do("POST", "/api-keys", {"name": "ci"}, after=save("key", ["data", "id"])))
step("api key patch", do("PATCH", "/api-keys/{key}", {"isActive": False}))
step("api keys after", do("GET", "/api-keys"))
step("api key delete", do("DELETE", "/api-keys/{key}"))
step("api key delete missing", do("DELETE", "/api-keys/{key}"))

step("system status", do("GET", "/system/status"))
step("cleanup", do("POST", "/system/maintenance/cleanup"))
step("revoke others", do("DELETE", "/account/sessions"))
step("mobile login", lambda c: login(c, mobile=True))
step("logout", do("POST", "/auth/logout"))
step("refresh after logout", do("POST", "/auth/refresh"))

go, rails = Client(GO), Client(RAILS)
fails = 0
for name, fn, keep in steps:
    a, b = fn(go), fn(rails)
    if a is None or b is None:
        continue
    sa, sb = summary(a, keep), summary(b, keep)
    extra = []
    for h in ("content-type", "content-disposition"):
        ha = a["headers"].get(h, "").replace(" ", "").lower()
        hb = b["headers"].get(h, "").replace(" ", "").lower()
        if ha.split(";filename")[0] != hb.split(";filename")[0] and not (h == "content-type" and ha.split(";")[0] == hb.split(";")[0]):
            extra.append(f"{h}: go={ha!r} rails={hb!r}")
    if sa != sb or extra:
        fails += 1
        print(f"✗ {name}")
        for k in sorted(set(sa) | set(sb)):
            if sa.get(k) != sb.get(k):
                print(f"    {k}:\n      go:    {json.dumps(sa.get(k))[:600]}\n      rails: {json.dumps(sb.get(k))[:600]}")
        for e in extra:
            print("    " + e)
    else:
        print(f"✓ {name} ({sa['status']})")
print(f"\n{len(steps) - fails}/{len(steps)} match")
sys.exit(1 if fails else 0)

#!/usr/bin/env python3
"""Connect the media apps to each other. Run by the media_host role as root on
the media server; see docs/media-host.md.

    wire-apps.py qbit <spec.json>    qBittorrent's own settings (stops it to edit)
    wire-apps.py apps <spec.json>    everything reached over the app APIs

Idempotent: it only adds what is missing and never changes or removes what is
already there (except Prowlarr apps listed in remove_apps), so settings made in the UIs stay. Each change prints one line
starting with "added" or "set"; nothing else is printed unless a step fails.
API keys are read from the apps' own config files and never printed. The
qBittorrent WebUI password comes in QBIT_PASSWORD, for both steps.
"""
import base64, configparser, hashlib, json, os, re, subprocess, sys
import urllib.error, urllib.parse, urllib.request
import xml.etree.ElementTree as ET

spec = json.load(open(sys.argv[2]))
root = spec["media_root"]
cfg = f"{root}/config"
failed = []


def say(msg):
    print(msg, flush=True)


def fail(msg):
    failed.append(msg)
    say(f"FAILED {msg}")


# ---------------------------------------------------------------- qBittorrent
def qbit_hash(password, salt):
    key = hashlib.pbkdf2_hmac("sha512", password.encode(), salt, 100000, 64)
    return f"@ByteArray({base64.b64encode(salt).decode()}:{base64.b64encode(key).decode()})"


def qbit():
    q = spec["qbit"]
    conf_path = f"{cfg}/qbittorrent/qBittorrent/qBittorrent.conf"
    cats_path = f"{cfg}/qbittorrent/qBittorrent/categories.json"
    conf = configparser.RawConfigParser(strict=False, interpolation=None)
    conf.optionxform = str
    conf.read(conf_path)

    # qBittorrent 5.x keeps WebUI settings in [WebUI] (older versions used
    # [Preferences] with a WebUI\ prefix, which 5.x ignores).
    want = {
        ("WebUI", "LocalHostAuth"): "false",
        ("WebUI", "AuthSubnetWhitelistEnabled"): "true" if q["trusted_subnets"] else "false",
        ("WebUI", "AuthSubnetWhitelist"): q["trusted_subnets"],
        ("WebUI", "Username"): q["username"],
        ("BitTorrent", "Session\\DefaultSavePath"): q["save_path"],
        ("BitTorrent", "Session\\TempPathEnabled"): "false",
        ("BitTorrent", "Session\\DisableAutoTMMByDefault"): "false",
    }
    todo = {k: v for k, v in want.items()
            if not conf.has_section(k[0]) or conf.get(*k, fallback=None) != v}
    stale = [k for k in (conf.options("Preferences") if conf.has_section("Preferences") else [])
             if k.startswith("WebUI\\")]

    password = os.environ.get("QBIT_PASSWORD", "")
    pw_key = ("WebUI", "Password_PBKDF2")
    if password:
        now = conf.get(*pw_key, fallback="").strip('"')
        m = re.fullmatch(r"@ByteArray\(([^:]+):([^)]+)\)", now)
        if not (m and qbit_hash(password, base64.b64decode(m.group(1))) == now):
            todo[pw_key] = '"' + qbit_hash(password, os.urandom(16)) + '"'

    cats = json.load(open(cats_path)) if os.path.exists(cats_path) else {}
    new_cats = {n: {"save_path": p} for n, p in q["categories"].items() if n not in cats}

    if not todo and not new_cats and not stale:
        return
    # qBittorrent writes its settings from memory when it stops, so edit only
    # while it is stopped.
    compose = ["docker", "compose", "-p", spec["project"]]
    subprocess.run(compose + ["stop", "qbittorrent"], cwd=root, check=True,
                   capture_output=True)
    try:
        conf.read(conf_path)
        for (sect, key), val in todo.items():
            if not conf.has_section(sect):
                conf.add_section(sect)
            conf.set(sect, key, val)
            say(f"set qBittorrent {key.split(chr(92))[-1]}")
        for k in stale:
            conf.remove_option("Preferences", k)
            say(f"set qBittorrent removed old [Preferences] {k}")
        with open(conf_path, "w") as f:
            conf.write(f, space_around_delimiters=False)
        if new_cats:
            cats.update(new_cats)
            with open(cats_path, "w") as f:
                json.dump(cats, f, indent=4)
            say(f"added qBittorrent categories {', '.join(new_cats)}")
    finally:
        subprocess.run(compose + ["start", "qbittorrent"], cwd=root, check=True,
                       capture_output=True)


# ----------------------------------------------------------------------- APIs
def api(base, path, key, method="GET", body=None, header="X-Api-Key", form=False):
    url = base + path
    data = None
    headers = {header: key, "Accept": "application/json"}
    if body is not None:
        if form:
            data = urllib.parse.urlencode(body).encode()
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        else:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=60) as r:
        raw = r.read()
    return json.loads(raw) if raw.strip() else None


def arr_key(app):
    text = open(f"{cfg}/{app}/config.xml").read()
    return re.search(r"<ApiKey>([^<]+)</ApiKey>", text).group(1)


def set_fields(item, values):
    """Set a schema item's fields by name. A value of "*Category" sets every
    category field except the post-import ones."""
    for f in item["fields"]:
        n = f["name"]
        if n in values:
            f["value"] = values[n]
        elif "*Category" in values and n.endswith("Category") and "Imported" not in n:
            f["value"] = values["*Category"]
    return item


def from_schema(base, ver, key, kind, impl, name, fields, extra=None):
    schema = api(base, f"/api/{ver}/{kind}/schema", key)
    item = next(s for s in schema if s["implementation"] == impl)
    item = set_fields(item, fields)
    item["name"] = name
    item.update(extra or {})
    return api(base, f"/api/{ver}/{kind}?forceSave=true", key, "POST", item)


def plex_token():
    p = f"{cfg}/plex/Library/Application Support/Plex Media Server/Preferences.xml"
    return ET.parse(p).getroot().get("PlexOnlineToken", "")


def arr(a):
    name, base, ver = a["name"], f"http://127.0.0.1:{a['port']}", a["api"]
    key = arr_key(a["config"])

    have = {r["path"].rstrip("/") for r in api(base, f"/api/{ver}/rootfolder", key)}
    qp = {p["name"]: p["id"] for p in api(base, f"/api/{ver}/qualityprofile", key)}
    mp = {}
    if ver == "v1":
        mp = {p["name"]: p["id"] for p in api(base, f"/api/{ver}/metadataprofile", key)}
    for rf in a["root_folders"]:
        if rf["path"].rstrip("/") in have:
            continue
        body = {"path": rf["path"], "name": rf.get("name", os.path.basename(rf["path"]))}
        if "quality" in rf:
            body["defaultQualityProfileId"] = qp[rf["quality"]]
        if "metadata" in rf:
            body["defaultMetadataProfileId"] = mp[rf["metadata"]]
        body.update(rf.get("extra", {}))
        api(base, f"/api/{ver}/rootfolder", key, "POST", body)
        say(f"added {name} root folder {rf['path']}")

    clients = api(base, f"/api/{ver}/downloadclient", key)
    if not any(c["implementation"] == "QBittorrent" for c in clients):
        from_schema(base, ver, key, "downloadclient", "QBittorrent", "qBittorrent",
                    {"host": "gluetun", "port": 8080, "*Category": a["category"],
                     "username": spec["qbit"]["username"],
                     "password": os.environ["QBIT_PASSWORD"]},
                    {"enable": True})
        say(f"added {name} download client qBittorrent ({a['category']})")

    if a.get("plex"):
        token = plex_token()
        notes = api(base, f"/api/{ver}/notification", key)
        if token and not any(n["implementation"] == "PlexServer" for n in notes):
            schema = api(base, f"/api/{ver}/notification/schema", key)
            item = next(s for s in schema if s["implementation"] == "PlexServer")
            set_fields(item, {"host": spec["plex_host"], "port": 32400,
                              "authToken": token, "updateLibrary": True})
            skip = {"onGrab", "onHealthIssue", "onHealthRestored",
                    "onApplicationUpdate", "onManualInteractionRequired"}
            for k in list(item):
                if (k.startswith("on") and k not in skip
                        and item.get("supports" + k[2:]) is True):
                    item[k] = True
            item["name"] = "Plex"
            api(base, f"/api/{ver}/notification?forceSave=true", key, "POST", item)
            say(f"added {name} connection Plex (library update on import)")
    return key


def prowlarr(keys):
    p = spec["prowlarr"]
    base, key = "http://127.0.0.1:9696", arr_key("prowlarr")
    apps = api(base, "/api/v1/applications", key)
    for x in apps:
        if x["name"] in p.get("remove_apps", []):
            api(base, f"/api/v1/applications/{x['id']}", key, "DELETE")
            say(f"set Prowlarr removed app {x['name']}")
    for app in p["apps"]:
        if any(x["name"] == app["name"] for x in apps):
            continue
        from_schema(base, "v1", key, "applications", app["implementation"], app["name"],
                    {"prowlarrUrl": "http://prowlarr:9696", "baseUrl": app["url"],
                     "apiKey": keys[app["name"]]},
                    {"syncLevel": "fullSync"})
        say(f"added Prowlarr app {app['name']}")

    tags = {t["label"]: t["id"] for t in api(base, "/api/v1/tag", key)}
    proxies = {x["name"] for x in api(base, "/api/v1/indexerProxy", key)}
    for px in p["proxies"]:
        if px["name"] in proxies:
            continue
        if px["tag"] not in tags:
            tags[px["tag"]] = api(base, "/api/v1/tag", key, "POST", {"label": px["tag"]})["id"]
        from_schema(base, "v1", key, "indexerProxy", px["implementation"], px["name"],
                    px["fields"], {"tags": [tags[px["tag"]]]})
        say(f"added Prowlarr proxy {px['name']} (indexers tagged '{px['tag']}')")


def seerr(keys):
    s = spec["seerr"]
    path = f"{cfg}/seerr/settings.json"
    if not os.path.exists(path):
        say("skipped Seerr: not set up yet")
        return
    key = json.load(open(path)).get("main", {}).get("apiKey")
    base = "http://127.0.0.1:5055"
    if any(r["hostname"] == s["radarr_host"] for r in api(base, "/api/v1/settings/radarr", key)):
        return
    radarr = {"hostname": s["radarr_host"], "port": s["radarr_port"], "apiKey": keys["Radarr"],
              "useSsl": False, "baseUrl": ""}
    test = api(base, "/api/v1/settings/radarr/test", key, "POST", radarr)
    prof = next(p for p in test["profiles"] if p["name"] == s["quality"])
    radarr.update({
        "name": "Radarr", "activeProfileId": prof["id"], "activeProfileName": prof["name"],
        "activeDirectory": s["root_folder"], "is4k": False, "isDefault": True,
        "minimumAvailability": "released", "syncEnabled": True, "preventSearch": False,
        "tags": [], "externalUrl": s["external_url"],
    })
    api(base, "/api/v1/settings/radarr", key, "POST", radarr)
    say("added Seerr server Radarr")


def detail(e):
    return e.read().decode()[:600].replace("\n", " ") if isinstance(e, urllib.error.HTTPError) else ""


def apps():
    keys = {a["name"]: arr_key(a["config"]) for a in spec["arrs"]}
    for a in spec["arrs"]:
        try:
            arr(a)
        except Exception as e:  # keep going: one app down should not stop the rest
            fail(f"{a['name']}: {e} {detail(e)}")
    for step in (prowlarr, seerr):
        try:
            step(keys)
        except Exception as e:
            fail(f"{step.__name__}: {e} {detail(e)}")


{"qbit": qbit, "apps": apps}[sys.argv[1]]()
sys.exit(1 if failed else 0)

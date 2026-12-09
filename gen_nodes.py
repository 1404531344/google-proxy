import json, os, urllib.parse, base64, re

D = r"D:\Tools\anti"
lines = []
for f in ("paw.txt", "rip.txt"):
    p = os.path.join(D, f)
    if not os.path.exists(p):
        continue
    for ln in open(p, encoding="utf-8", errors="ignore"):
        ln = ln.strip()
        if "://" in ln:
            lines.append(ln)

def parse(uri):
    scheme, rest = uri.split("://", 1)
    name = ""
    if "#" in rest:
        rest, frag = rest.split("#", 1)
        name = urllib.parse.unquote(frag)
    if "?" in rest:
        body, q = rest.split("?", 1)
    else:
        body, q = rest, ""
    params = {}
    for kv in q.split("&"):
        if not kv:
            continue
        if "=" in kv:
            k, v = kv.split("=", 1)
            params[k] = urllib.parse.unquote(v)
        else:
            params[kv] = ""
    if scheme == "ss":
        # ss://base64(method:pass)@host:port  or ss://method:pass@host:port
        if "@" in body:
            userinfo, hostport = body.rsplit("@", 1)
            try:
                dec = base64.b64decode(userinfo + "=" * (-len(userinfo) % 4)).decode()
                method, pwd = dec.split(":", 1)
            except Exception:
                return None
            host, port = hostport.rsplit(":", 1)
            ob = {"type": "shadowsocks", "tag": "proxy", "server": host,
                  "server_port": int(port), "method": method, "password": pwd, "name": name or host}
            return ob
    if "@" not in body:
        return None
    userinfo, hostport = body.rsplit("@", 1)
    host, port = hostport.rsplit(":", 1)
    port = int(port.split("/")[0])
    if scheme == "anytls":
        ob = {"type": "anytls", "tag": "proxy", "server": host, "server_port": port,
              "password": userinfo, "name": name or host,
              "tls": {"enabled": True, "server_name": params.get("sni", ""),
                      "insecure": True,
                      "utls": {"enabled": True, "fingerprint": params.get("fp", "chrome")}}}
        if not ob["tls"]["server_name"]:
            ob["tls"].pop("server_name")
        return ob
    if scheme == "vless":
        tls = {"enabled": True, "utls": {"enabled": True, "fingerprint": params.get("fp", "chrome")}}
        if params.get("sni"):
            tls["server_name"] = params["sni"]
        if params.get("security") == "reality" and params.get("pbk"):
            tls["reality"] = {"enabled": True, "public_key": params["pbk"],
                              "short_id": params.get("sid", "")}
            tls.pop("utls", None)
        ob = {"type": "vless", "tag": "proxy", "server": host, "server_port": port,
              "uuid": userinfo, "name": name or host, "tls": tls}
        if params.get("flow"):
            ob["flow"] = params["flow"]
        if params.get("type") == "ws" or params.get("type") == "websocket":
            ob["transport"] = {"type": "ws", "path": params.get("path", "/"),
                               "headers": {"Host": params.get("host", "")}}
        return ob
    return None

nodes, seen = [], set()
for i, uri in enumerate(lines):
    try:
        ob = parse(uri)
    except Exception:
        ob = None
    if not ob:
        continue
    key = (ob["server"], ob["server_port"], ob.get("uuid") or ob.get("password"))
    if key in seen:
        continue
    seen.add(key)
    nm = ob.pop("name")
    ob["label"] = nm
    nodes.append(ob)

# 排序：香港 > 台湾 > 日本 > 其他
def rank(n):
    nm = n["label"]
    for i, k in enumerate(("香港", "HK", "台湾", "TW", "日本", "JP")):
        if k in nm:
            return i
    return 99
nodes.sort(key=rank)
json.dump(nodes, open(os.path.join(D, "nodes_all.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=1)
print("total", len(nodes))
for n in nodes[:12]:
    print(" ", n["label"], "|", n["type"], n["server"], n["server_port"])

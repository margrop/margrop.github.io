"""首次部署工具。仅使用 Python 3 标准库，默认只生成本地文件。"""
import argparse, hashlib, ipaddress, json, os, re, secrets, sys, time
from pathlib import Path
from urllib import request, parse

ROOT = Path(__file__).resolve().parent
NAME = "xianyu-auto-reply"
SERVICES = "mysql redis backend-web websocket scheduler frontend".split()
REG = "registry.cn-shanghai.aliyuncs.com/zhinian-software/xianyu-"
IMAGES = {s: REG+s+":"+{"mysql":"8.0","redis":"7-alpine"}.get(s,"latest") for s in SERVICES}
OUT = ROOT / "private-stack.yml"

def check(ok, msg):
    if not ok:
        raise SystemExit(msg)

def prepare(legacy):
    data = (ROOT/"docker-compose.yml").read_bytes().replace(b"\r\n", b"\n")
    check(hashlib.sha256(data).hexdigest()=="39963813a07fd786046bd89b4ddaa3a7f9c102eee4329f789afe43c5b38b502d", "Wrong upstream file")
    cfg = data.decode()
    for s, image in IMAGES.items():
        cfg, count = re.subn(r"(?m)^  "+s+r":\n(?:    image: .*\n|    build:\n      context: .\n      dockerfile: .*\n)", "  "+s+":\n    image: "+image+"\n    pull_policy: never\n", cfg)
        check(count==1, "Unexpected service")
    cfg = cfg.replace("unless-stopped","always")
    for key in ("MYSQL_ROOT_PASSWORD","MYSQL_PASSWORD","REDIS_PASSWORD","INTERNAL_API_TOKEN","EXTERNAL_API_KEY"):
        cfg = re.sub(r"\$\{"+key+r":-[^}]*\}", secrets.token_hex(32), cfg)
    cfg = re.sub(r"\$\{ENABLE_REMOTE_[A-Z_]+:-true\}", "false", cfg)
    cfg = re.sub(r"\$\{FRONTEND_BIND_ADDRESS:-[^}]*\}",str(ipaddress.IPv4Address(bytes([127,0,0,1]))),cfg)
    cfg = cfg.replace("$"+"{FRONTEND_PORT:-9000}", "9080")
    if legacy:
        cfg = cfg.replace("      - --character-set-server", "      - --default-authentication-plugin=mysql_native_password\n      - --character-set-server",1)
    with open(os.open(OUT,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600),"w",encoding="utf8") as f:
        f.write(cfg)
    print("Created private-stack.yml. Keep private. Review before use.")

class NoRedirect(request.HTTPRedirectHandler):
    def redirect_request(self,*args):
        return None

def deploy():
    url = os.environ["PORTAINER_URL"].rstrip("/")
    u = parse.urlsplit(url)
    check(u.scheme=="https" and u.hostname and not (u.username or u.query or u.fragment),"HTTPS required")
    eid = str(int(os.environ["ENDPOINT_ID"]))
    proxy = "/endpoints/"+eid+"/docker"
    opener=request.build_opener(request.ProxyHandler({}),NoRedirect)
    def api(path, payload=None):
        req=request.Request(url+"/api"+path,None if payload is None else json.dumps(payload).encode(),
                            {"X-API-Key":os.environ["PORTAINER_TOKEN"],"Content-Type":"application/json"})
        with opener.open(req,timeout=180) as res:
            return json.load(res)
    cfg=OUT.read_text(encoding="utf8")
    check(not any(x["Name"]==NAME for x in api("/stacks")), "Stack exists")
    check(not any(n.lstrip("/") in ["xianyu-"+s for s in SERVICES] for c in api(proxy+"/containers/json?all=1") for n in c["Names"]), "Container exists")
    check(not any(v["Name"].startswith(NAME+"_") for v in api(proxy+"/volumes").get("Volumes") or []),"Existing volumes")
    tags={t for i in api(proxy+"/images/json") for t in i.get("RepoTags") or []}
    check(set(IMAGES.values())<=tags, "Load all six images first")
    api("/stacks/create/standalone/string?endpointId="+eid,{"name":NAME,"stackFileContent":cfg,"env":[]})
    for _ in range(36):
        time.sleep(10)
        rows=[api(proxy+"/containers/xianyu-"+s+"/json") for s in SERVICES]
        states=[c["State"].get("Health",{}).get("Status","unknown") for c in rows]
        print(" ".join(s+"="+v for s,v in zip(SERVICES,states)))
        if all(v=="healthy" for v in states) and all(c["HostConfig"]["RestartPolicy"]["Name"]=="always" for c in rows):
            return
    raise SystemExit("Check stack and logs locally")

if __name__=="__main__":
    p=argparse.ArgumentParser()
    g=p.add_mutually_exclusive_group()
    g.add_argument("--apply",action="store_true")
    g.add_argument("--legacy80",action="store_true")
    g.add_argument("--images",action="store_true")
    args=p.parse_args()
    try:
        if args.images:
            print("\n".join(IMAGES.values()))
        elif args.apply:
            deploy()
        else:
            prepare(args.legacy80)
    except Exception as exc:
        sys.exit(type(exc).__name__+" - stopped. Check local files, settings and Portainer before retrying.")

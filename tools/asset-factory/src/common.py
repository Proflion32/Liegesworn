import base64
import json
import os
import queue
import re
import shutil
import subprocess
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass

USER_AGENT = "liegesworn-factory"


@dataclass
class Runtime:
    work: str
    base: str
    gpus: list
    caps: list
    colab: bool

    @classmethod
    def detect(cls):
        kaggle = os.path.exists("/kaggle")
        colab = "COLAB_RELEASE_TAG" in os.environ
        work = "/kaggle/working/factory" if kaggle else "/content/factory"
        base = "/tmp/factory" if shutil.disk_usage("/tmp").free > 25e9 else work + "/big"
        os.makedirs(base, exist_ok=True)
        out = subprocess.run(["nvidia-smi", "--query-gpu=index,name,memory.total,compute_cap", "--format=csv,noheader"],
                             capture_output=True, text=True).stdout.strip().splitlines()
        if not out:
            raise SystemExit("No GPU. Kaggle: Settings -> Accelerator -> GPU T4 x2. Colab: Runtime -> Change runtime type -> T4 GPU.")
        caps = sorted({int(line.split(",")[3].strip().replace(".", "")) for line in out})
        print("GPUs:", *out, sep="\n  ")
        return cls(work, base, out, caps, colab)


def fetch(url, timeout=60):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": USER_AGENT}), timeout=timeout) as r:
        return r.read()


def ensure_uv():
    if shutil.which("uv") is None:
        subprocess.run("curl -LsSf https://astral.sh/uv/install.sh | sh", shell=True, check=True, capture_output=True)
        os.environ["PATH"] = os.path.expanduser("~/.local/bin") + ":" + os.environ["PATH"]


def child_env(**extra):
    return dict(os.environ, MPLBACKEND="Agg", **extra)


def safe_name(s, default="asset"):
    s = re.sub(r"[^a-zA-Z0-9_-]+", "-", str(s or "")).strip("-").lower()
    return s[:48] or default


def start_tunnel(port, workdir):
    cf = os.path.join(workdir, "cloudflared")
    if not os.path.exists(cf):
        urllib.request.urlretrieve(
            "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64", cf + ".part")
        os.rename(cf + ".part", cf)
        os.chmod(cf, 0o755)
    log = os.path.join(workdir, f"tunnel-{port}.log")
    proc = subprocess.Popen([cf, "tunnel", "--no-autoupdate", "--url", f"http://localhost:{port}"],
                            stdout=open(log, "w"), stderr=subprocess.STDOUT)
    for _ in range(90):
        m = re.search(r"https://[a-z0-9-]+\.trycloudflare\.com", open(log).read())
        if m:
            time.sleep(4)
            return m.group(0), proc
        time.sleep(1)
    raise RuntimeError("Tunnel did not start:\n" + open(log).read()[-2000:])


def keep_alive(board, idle_minutes=30, max_hours=6, colab=False):
    start = time.time()
    while True:
        time.sleep(60)
        idle = (time.time() - board.last_activity) / 60
        print(time.strftime("%H:%M"), f"| busy {board.busy()} | idle {idle:.0f} min | {board.sink.last_log()[:80]}", flush=True)
        if board.busy() == 0 and idle > idle_minutes:
            print("Idle limit reached.")
            break
        if time.time() - start > max_hours * 3600:
            print("Time limit reached.")
            break
    time.sleep(5)
    if colab:
        from google.colab import runtime
        runtime.unassign()
    else:
        print("Stopped. Press 'Stop session' on Kaggle.")


class GitHubAPI:
    def __init__(self, repo, token, api="https://api.github.com"):
        self.repo, self.token, self.api = repo, token, api.rstrip("/")

    def call(self, method, path, body=None):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(f"{self.api}/repos/{self.repo}{path}", data=data, method=method, headers={
            "Authorization": f"Bearer {self.token}", "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28", "User-Agent": USER_AGENT})
        if data is not None:
            req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                return e.code, json.loads(raw)
            except ValueError:
                return e.code, {"message": raw[:300].decode(errors="replace")}


class GitHubSink:
    def __init__(self, repo, token, branch="assets-inbox", prefix="assets", api="https://api.github.com"):
        self.enabled = bool(repo and token)
        self.gh = GitHubAPI(repo, token, api) if self.enabled else None
        self.branch, self.prefix = branch, prefix.strip("/")
        self.q = queue.Queue()
        self.log = []
        if self.enabled:
            threading.Thread(target=self._worker, daemon=True).start()

    def last_log(self):
        return self.log[-1] if self.log else "-"

    def check(self):
        if not self.enabled:
            return "GitHub: off (set the GITHUB_REPO and GITHUB_TOKEN secrets)"
        code, info = self.gh.call("GET", "")
        if code != 200:
            return f"GitHub: cannot see the repo ({code}: {info.get('message')})"
        if not info.get("permissions", {}).get("push", True):
            return "GitHub: the token cannot push (needs Contents: read and write)"
        self._ensure_branch(info.get("default_branch", "main"))
        return f"GitHub: {self.gh.repo} -> {self.branch}/{self.prefix}"

    def _ensure_branch(self, default_branch):
        if self.gh.call("GET", f"/git/ref/heads/{self.branch}")[0] == 200:
            return
        code, ref = self.gh.call("GET", f"/git/ref/heads/{default_branch}")
        if code == 200:
            self.gh.call("POST", "/git/refs", {"ref": f"refs/heads/{self.branch}", "sha": ref["object"]["sha"]})
        else:
            self.gh.call("PUT", f"/contents/{self.prefix}/README.md", {
                "message": "Create asset inbox", "branch": self.branch,
                "content": base64.b64encode(b"Generated assets land here.\n").decode()})

    def push(self, files, message):
        if self.enabled and files:
            self.q.put((files, message))

    def delete(self, path, sha, message):
        if self.enabled:
            self.gh.call("DELETE", f"/contents/{self.prefix}/{path}", {"message": message, "sha": sha, "branch": self.branch})

    def _worker(self):
        while True:
            files, message = self.q.get()
            for attempt in range(5):
                err = self._commit(files, message)
                if err is None:
                    self.log.append(f"pushed: {message}")
                    break
                time.sleep(3 + attempt * 4)
            else:
                self.log.append(f"push failed '{message}': {err}")

    def _commit(self, files, message):
        code, ref = self.gh.call("GET", f"/git/ref/heads/{self.branch}")
        if code != 200:
            return f"branch lookup {code}"
        head = ref["object"]["sha"]
        code, commit = self.gh.call("GET", f"/git/commits/{head}")
        if code != 200:
            return f"commit lookup {code}"
        tree = []
        for path, data in files.items():
            code, blob = self.gh.call("POST", "/git/blobs", {"content": base64.b64encode(data).decode(), "encoding": "base64"})
            if code != 201:
                return f"blob {code}: {blob.get('message')}"
            tree.append({"path": f"{self.prefix}/{path}", "mode": "100644", "type": "blob", "sha": blob["sha"]})
        code, new_tree = self.gh.call("POST", "/git/trees", {"base_tree": commit["tree"]["sha"], "tree": tree})
        if code != 201:
            return f"tree {code}"
        code, new_commit = self.gh.call("POST", "/git/commits", {"message": message, "tree": new_tree["sha"], "parents": [head]})
        if code != 201:
            return f"commit {code}"
        code, _ = self.gh.call("PATCH", f"/git/refs/heads/{self.branch}", {"sha": new_commit["sha"]})
        return None if code == 200 else f"ref update {code}"


class GitHubQueue:
    def __init__(self, sink, kind, handler, every=20):
        self.sink, self.kind, self.handler, self.every = sink, kind, handler, every
        self.seen = set()
        if sink.enabled:
            threading.Thread(target=self._loop, daemon=True).start()

    def _loop(self):
        while True:
            try:
                self._poll()
            except Exception as e:
                self.sink.log.append(f"queue error: {e!r}")
            time.sleep(self.every)

    def _poll(self):
        gh, branch = self.sink.gh, self.sink.branch
        folder = f"{self.sink.prefix}/queue/{self.kind}"
        code, items = gh.call("GET", f"/contents/{folder}?ref={branch}")
        if code != 200 or not isinstance(items, list):
            return
        for it in sorted(items, key=lambda i: i["name"]):
            if not it["name"].endswith(".json") or it["sha"] in self.seen:
                continue
            self.seen.add(it["sha"])
            code, f = gh.call("GET", f"/contents/{folder}/{it['name']}?ref={branch}")
            if code != 200:
                continue
            try:
                req = json.loads(base64.b64decode(f["content"]))
            except ValueError as e:
                self.sink.log.append(f"bad request {it['name']}: {e!r}")
                continue
            reqs = req if isinstance(req, list) else [req]
            for r in reqs:
                self.handler(dict(r, request_file=it["name"]))
            self.sink.delete(f"queue/{self.kind}/{it['name']}", it["sha"], f"Accept {self.kind} request {it['name']}")
            self.sink.log.append(f"accepted {len(reqs)} {self.kind} job(s) from {it['name']}")

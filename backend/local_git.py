#!/usr/bin/env python3
"""Unified local Git scanner, Git LFS detector, and safe Git action runner for OMX-GitHUD-LFS.

Combines omarchy-git-tracker (discovery, forge links, commit/push/pull/merge/abort/remote)
with foamy-github's per-repository Git LFS detection & trust safety model.

Usage:
  local_git.py scan [--fetch] [--depth N] [--remote NAME] [--trusted-json JSON] [--host FROM=TO]... [--exclude PATH]... ROOT...
  local_git.py act <commit|push|pull|pull-ff|merge|remote|abort|fetch|switch|create-branch|
                    stash|stash-pop|stash-list|conflicts|resolve|lfs-track|lfs-migrate>
                PATH [ARG1] [ARG2]
"""
import functools
import json
import os
import re
import stat
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

SKIP_DIRS = {"node_modules", "venv", ".venv", "__pycache__", "target", "build", "dist"}
MAX_REPOS = 400
MAX_TEXT = 200
MAX_ATTR_BYTES = 131072
HOST_RE = re.compile(r"^[A-Za-z0-9.-]+(:\d+)?$")
PATH_RE = re.compile(r"^[A-Za-z0-9._~/-]+$")
BRANCH_RE = re.compile(r"^[A-Za-z0-9._/+-]+$")
PATTERN_RE = re.compile(r"^[A-Za-z0-9._/*?\[\]-]{1,160}$")
REL_PATH_RE = re.compile(r"^[A-Za-z0-9._~/-]+$")
REMOTE_NAME_RE = re.compile(r"^[A-Za-z0-9._/-]{1,64}$")
REMOTE_RE = re.compile(
    r"^(?:https://[A-Za-z0-9.-]+(?::\d+)?/[A-Za-z0-9._~/-]+"
    r"|ssh://[A-Za-z0-9._-]+@[A-Za-z0-9][A-Za-z0-9.-]*(?::\d+)?/[A-Za-z0-9._~/-]+"
    r"|[A-Za-z0-9._-]+@[A-Za-z0-9][A-Za-z0-9.-]*:[A-Za-z0-9._~][A-Za-z0-9._~/-]*)$"
)

SAFE_CONFIG = [
    ("core.fsmonitor", "false"),
    ("core.hooksPath", "/dev/null"),
    ("log.showSignature", "false"),
]
FETCH_RISK_RE = re.compile(
    r"^(core\.(gitproxy|askpass|sshcommand|alternaterefscommand)|credential\..*"
    r"|remote\..*\.(uploadpack|receivepack)|protocol\..*|url\..*"
    r"|http\..*(proxy|sslverify|extraheader))$",
    re.S | re.I,
)
# core.worktree can redirect git at an attacker-chosen directory; the other
# keys make git read attribute/ignore files the user did not choose. A
# repository that sets any of them is not inspected or acted on.
REPO_LAYOUT_RISK_RE = re.compile(r"^core\.(worktree|gitdir|attributesfile|excludesfile)$", re.I)
ENV = {
    **os.environ,
    "GIT_TERMINAL_PROMPT": "0",
    "GIT_OPTIONAL_LOCKS": "0",
    "GIT_ASKPASS": "",
    "SSH_ASKPASS": "",
    "GIT_SSH_COMMAND": "ssh -o BatchMode=yes",
}
FORGES = {
    "github": "github",
    "gitlab": "gitlab",
    "gitea": "gitea",
    "forgejo": "gitea",
    "bitbucket": "bitbucket",
}

HINTS = [
    (
        ("Permission denied (publickey)", "Host key verification failed"),
        "Hint: your SSH key isn't set up for this host. Add it with ssh-add or switch the remote to https.",
    ),
    (
        ("could not read Username", "Authentication failed", "terminal prompts disabled"),
        "Hint: this remote needs a login. Set up a git credential helper (e.g. `gh auth setup-git`) or an SSH key.",
    ),
    (
        ("[rejected]", "fetch first", "non-fast-forward"),
        "Hint: the remote has commits you don't have yet. Pull first, then push.",
    ),
    (
        ("Need to specify how to reconcile", "Not possible to fast-forward"),
        "Hint: your branch and the remote have both moved. Set `git config pull.rebase false` to merge, or pull in a terminal.",
    ),
    (
        ("CONFLICT", "Automatic merge failed"),
        "Hint: fix the conflicted files, then commit from here, or press Abort merge.",
    ),
    (
        ("Please tell me who you are",),
        "Hint: set your name and email with `git config --global user.name` and `user.email`.",
    ),
]


def clip(value, limit=MAX_TEXT):
    value = str(value or "").replace("\n", " ").strip()
    return value[:limit]


def read_bounded_no_follow(path, limit=MAX_ATTR_BYTES):
    """Read at most ``limit`` bytes from a repository-controlled regular file.

    O_NONBLOCK keeps a FIFO or socket swapped in at the path from blocking the
    open, then fstat rejects anything that is not a regular file before a byte
    is read. O_NOFOLLOW rejects symlinks for the same reason.
    """
    flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    try:
        fd = os.open(path, flags)
    except OSError:
        return ""
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return ""
        data = os.read(fd, limit)
        return data.decode("utf-8", errors="ignore")
    except OSError:
        return ""
    finally:
        os.close(fd)


def detect_lfs(repo_path):
    """Detect Git LFS usage via bounded no-follow reads of .gitattributes, info/attributes, or .lfsconfig."""
    try:
        if os.path.isfile(os.path.join(repo_path, ".lfsconfig")) and not os.path.islink(
            os.path.join(repo_path, ".lfsconfig")
        ):
            return True
    except OSError:
        pass
    attrs = read_bounded_no_follow(os.path.join(repo_path, ".gitattributes"))
    if "filter=lfs" in attrs:
        return True
    git_dir = os.path.join(repo_path, ".git")
    if os.path.isdir(git_dir):
        info_attrs = read_bounded_no_follow(os.path.join(git_dir, "info", "attributes"))
        if "filter=lfs" in info_attrs:
            return True
    return False


def repo_identity(repo_path):
    """Return stable realpath + stat identity for per-repo LFS trust."""
    try:
        real = os.path.realpath(repo_path)
        st = os.stat(os.path.join(real, ".git"))
        return {"realPath": real, "dev": int(st.st_dev), "ino": int(st.st_ino)}
    except OSError:
        return {"realPath": os.path.abspath(repo_path), "dev": 0, "ino": 0}


def is_trusted_repo(ident, trusted_list):
    real = ident.get("realPath", "")
    for entry in trusted_list or []:
        if isinstance(entry, str) and entry == real:
            return True
        if isinstance(entry, dict):
            if entry.get("realPath") == real and (
                not entry.get("ino") or (entry.get("dev") == ident.get("dev") and entry.get("ino") == ident.get("ino"))
            ):
                return True
    return False


def find_repos(root, depth, exclude=()):
    found = []
    stack = [(root, 0)]
    while stack and len(found) < MAX_REPOS:
        path, level = stack.pop()
        if path in exclude:
            continue
        try:
            entries = list(os.scandir(path))
        except OSError:
            continue
        if any(e.name == ".git" for e in entries):
            found.append(path)
            continue
        if level >= depth:
            continue
        for e in entries:
            try:
                if e.is_dir(follow_symlinks=False) and not e.name.startswith(".") and e.name not in SKIP_DIRS:
                    stack.append((e.path, level + 1))
            except OSError:
                pass
    return found


def parse_hosts(entries):
    out = {}
    for entry in entries:
        key, _, value = entry.partition("=")
        web, kind = "", ""
        for tok in value.split():
            if tok.lower() in FORGES:
                kind = FORGES[tok.lower()]
            elif HOST_RE.match(tok) and tok[0].isalnum():
                web = tok
        if key.strip():
            out[key.strip().lower()] = (web, kind)
    return out


def guess_forge(host):
    host = host.split(":")[0].lower()
    if host == "github.com" or host.startswith("github."):
        return "github"
    if "gitlab" in host:
        return "gitlab"
    if host == "bitbucket.org":
        return "bitbucket"
    if host == "codeberg.org" or "gitea" in host or "forgejo" in host:
        return "gitea"
    return ""


@functools.lru_cache(maxsize=None)
def ssh_hostname(alias):
    try:
        r = subprocess.run(["ssh", "-G", "--", alias], capture_output=True, text=True, timeout=5, env=ENV)
    except (subprocess.TimeoutExpired, OSError):
        return alias
    for line in r.stdout.splitlines():
        if line.startswith("hostname "):
            name = line[9:].strip()
            return name if HOST_RE.match(name) and name[0].isalnum() else alias
    return alias


def web_url(remote, hosts=None, resolve=None):
    remote = (remote or "").strip()
    m = re.match(r"^(?:ssh://)?[\w.-]+@([^:/]+)[:/](.+)$", remote) or re.match(
        r"^https?://(?:[^@/]+@)?([^/]+)/(.+)$", remote
    )
    if not m:
        return "", ""
    host, path = m.group(1), m.group(2)
    if path.endswith(".git"):
        path = path[:-4]
    if remote.startswith("ssh://"):
        path = re.sub(r"^\d+/", "", path)
    path = path.strip("/")
    if not HOST_RE.match(host) or not host[0].isalnum() or not path or not PATH_RE.match(path) or ".." in path:
        return "", ""
    hosts = hosts or {}
    web, kind = hosts.get(host.lower(), ("", ""))
    if not web and resolve and not remote.startswith(("http://", "https://")):
        host = resolve(host)
        web2, kind2 = hosts.get(host.lower(), ("", ""))
        web, kind = web2, kind or kind2
    host = web or host
    return "https://%s/%s" % (host, path), kind or guess_forge(host)


def parse_status(text):
    s = {
        "branch": "",
        "upstream": "",
        "ahead": 0,
        "behind": 0,
        "staged": 0,
        "modified": 0,
        "untracked": 0,
        "conflicts": 0,
    }
    for line in text.splitlines():
        if line.startswith("# branch.head "):
            s["branch"] = clip(line[14:], 80)
        elif line.startswith("# branch.upstream "):
            s["upstream"] = clip(line[18:], 120)
        elif line.startswith("# branch.ab "):
            parts = line.split()
            s["ahead"], s["behind"] = abs(int(parts[2])), abs(int(parts[3]))
        elif line.startswith(("1 ", "2 ")):
            xy = line[2:4]
            if xy[0] != ".":
                s["staged"] += 1
            if xy[1] != ".":
                s["modified"] += 1
        elif line.startswith("u "):
            s["conflicts"] += 1
        elif line.startswith("? "):
            s["untracked"] += 1
    return s


def local_keys(path):
    r = subprocess.run(
        ["git", "-C", path, "config", "--list", "--show-scope", "-z"],
        capture_output=True,
        text=True,
        timeout=15,
        env=ENV,
    )
    if r.returncode != 0:
        return None
    parts = r.stdout.split("\0")
    return [
        entry.split("\n", 1)[0]
        for scope, entry in zip(parts[::2], parts[1::2])
        if scope in ("local", "worktree")
    ]


def repo_filter_names(keys):
    """Names of repository-local filter drivers that safe_env must disable."""
    names = set()
    for key in keys:
        if key.startswith("filter.") and key.count(".") >= 2:
            name = key[len("filter.") : key.rindex(".")]
            if name:
                names.add(name)
    return names


def safe_env(keys, trusted=False):
    if trusted:
        return dict(ENV)
    config = list(SAFE_CONFIG)
    names = repo_filter_names(keys)
    for name in sorted(names):
        config += [("filter.%s.%s" % (name, part), "") for part in ("clean", "smudge", "process")]
        config.append(("filter.%s.required" % name, "false"))
    env = {k: v for k, v in ENV.items() if not k.startswith(("GIT_CONFIG_KEY_", "GIT_CONFIG_VALUE_"))}
    env["GIT_CONFIG_COUNT"] = str(len(config))
    for i, (key, value) in enumerate(config):
        env["GIT_CONFIG_KEY_%d" % i], env["GIT_CONFIG_VALUE_%d" % i] = key, value
    return env


def git(path, env, *args, timeout=15):
    r = subprocess.run(["git", "-C", path, *args], capture_output=True, text=True, timeout=timeout, env=env)
    return r.stdout if r.returncode == 0 else ""


def remotes(path, env, repo, prefer, hosts):
    names = sorted(git(path, env, "remote").split(), key=lambda n: (n != prefer, n != "origin"))[:10]
    refs = {}
    for line in git(path, env, "for-each-ref", "--format=%(refname)%09%(objectname)%09%(symref)", "refs/remotes").splitlines():
        ref, sha, sym = (line.split("\t") + ["", ""])[:3]
        refs[ref] = (sha, sym)
    out = []
    for n in names:
        if not valid_remote_name(n):
            continue
        url, forge = web_url(git(path, env, "remote", "get-url", n).strip(), hosts, ssh_hostname)
        tip = refs.get("refs/remotes/%s/%s" % (n, repo["branch"]))
        default = refs.get("refs/remotes/%s/HEAD" % n, ("", ""))[1]
        prefix = "refs/remotes/%s/" % n
        out.append({
            "name": clip(n, 40),
            "url": url,
            "forge": forge,
            "pushed": bool(tip),
            "synced": bool(tip) and tip[0] == repo["head"],
            "defaultBranch": clip(default[len(prefix) :], 80) if default.startswith(prefix) else "",
        })
    return out


def inspect(path, fetch, prefer="origin", hosts=None, trusted_list=None):
    home = os.path.expanduser("~")
    ident = repo_identity(path)
    lfs = detect_lfs(path)
    trusted = is_trusted_repo(ident, trusted_list)
    repo = {
        "name": clip(os.path.basename(path), 80),
        "path": path,
        "realPath": ident["realPath"],
        "dev": ident["dev"],
        "ino": ident["ino"],
        "displayPath": clip("~" + path[len(home) :] if path.startswith(home) else path),
        "usesLfs": lfs,
        "trusted": trusted,
        "error": "",
    }
    try:
        fetch_failed = False
        keys = local_keys(path)
        if keys is None:
            repo["error"] = "unreadable config"
            return repo
        if any(REPO_LAYOUT_RISK_RE.match(k) for k in keys):
            repo["error"] = "unsafe repo config"
            return repo
        # LFS trust only marks a repository as safe for LFS inspection. It
        # must never re-enable hooks, fsmonitor, filters or transport commands.
        env = safe_env(keys, trusted=False)
        if fetch:
            if any(FETCH_RISK_RE.match(k) for k in keys):
                fetch_failed = "fetch skipped: repo config"
            elif not safe_remote_urls(path, env):
                fetch_failed = "fetch skipped: unsafe remote"
            elif (
                subprocess.run(
                    ["git", "-C", path, "fetch", "--quiet", "--prune", "--no-recurse-submodules"],
                    capture_output=True,
                    timeout=30,
                    env=env,
                ).returncode
                != 0
            ):
                fetch_failed = "fetch failed"
        repo.update(parse_status(git(path, env, "status", "--porcelain=v2", "--branch", "--ignore-submodules=all")))
        log = git(path, env, "log", "-1", "--format=%ct%x09%s").strip().split("\t", 1)
        repo["lastCommit"] = int(log[0]) if log[0].isdigit() else 0
        repo["subject"] = clip(log[1] if len(log) > 1 else "")
        repo["stashes"] = len(git(path, env, "stash", "list").splitlines())
        heads = git(path, env, "for-each-ref", "--sort=-committerdate", "--format=%(refname:short)", "refs/heads").split()
        repo["branches"] = [clip(b, 80) for b in heads if b != repo["branch"]][:30]
        repo["merging"] = bool(git(path, env, "rev-parse", "-q", "--verify", "MERGE_HEAD").strip())
        conflicted = git(path, env, "diff", "--name-only", "--diff-filter=U")
        repo["conflictFiles"] = [clip(name, 140) for name in conflicted.splitlines() if name.strip()][:30]
        head = git(path, env, "rev-parse", "-q", "--verify", "HEAD").strip()
        repo["head"] = head if re.match(r"^[0-9a-f]{7,64}$", head) else ""
        repo["remotes"] = remotes(path, env, repo, prefer, hosts)
        repo["hasRemote"] = bool(repo["remotes"])
        first = repo["remotes"][0] if repo["remotes"] else {}
        repo["url"], repo["forge"] = first.get("url", ""), first.get("forge", "")
        if fetch_failed:
            repo["error"] = fetch_failed
    except (subprocess.TimeoutExpired, OSError) as e:
        repo["error"] = clip(type(e).__name__)
    return repo


def scan_main(argv):
    fetch, depth, roots, exclude, prefer, hosts, trusted = False, 4, [], set(), "origin", [], []
    it = iter(argv)
    for a in it:
        if a == "--fetch":
            fetch = True
        elif a == "--remote":
            prefer = next(it, "origin")
        elif a == "--host":
            hosts.append(next(it, ""))
        elif a == "--depth":
            depth = max(1, min(8, int(next(it, "4"))))
        elif a == "--exclude":
            exclude.add(os.path.abspath(os.path.expanduser(next(it, ""))))
        elif a == "--trusted-json":
            try:
                raw = json.loads(next(it, "[]"))
                if isinstance(raw, list):
                    trusted = raw
            except ValueError:
                trusted = []
        else:
            roots.append(os.path.abspath(os.path.expanduser(a)))
    paths = []
    for root in roots or [os.path.expanduser("~")]:
        for p in find_repos(root, depth, exclude):
            if p not in paths:
                paths.append(p)
    parsed_hosts = parse_hosts(hosts)
    with ThreadPoolExecutor(max_workers=8) as pool:
        repos = list(pool.map(lambda p: inspect(p, fetch, prefer, parsed_hosts, trusted), paths[:MAX_REPOS]))
    json.dump({"repos": repos, "fetched": fetch}, sys.stdout)


def action_git(env, path, *args, timeout=90):
    r = subprocess.run(["git", "-C", path, *args], capture_output=True, text=True, timeout=timeout, env=env)
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def valid_branch(name):
    return bool(BRANCH_RE.match(name)) and not name.startswith("-") and ".." not in name


def valid_remote_name(name):
    return bool(REMOTE_NAME_RE.match(name)) and not name.startswith("-") and ".." not in name


def safe_remote_urls(path, env):
    """Only https/ssh/scp-style remotes are fetchable or pushable.

    A repository-controlled ``remote.*.url`` of ``file://``, ``ext::`` or a
    local path can make git read or write outside the repository, so reject it
    before any network action.
    """
    out = git(path, env, "config", "--get-regexp", r"^remote\..*\.(url|pushurl)$")
    for line in out.splitlines():
        parts = line.split(None, 1)
        if len(parts) != 2 or not REMOTE_RE.match(parts[1].strip()):
            return False
    return True


def run_action(action, path, arg="", into=""):
    if not os.path.isdir(os.path.join(path, ".git")) and not os.path.isfile(os.path.join(path, ".git")):
        return False, "not a git repository"
    keys = local_keys(path)
    if keys is None:
        return False, "unreadable config"
    if any(REPO_LAYOUT_RISK_RE.match(k) for k in keys):
        return False, "refusing action: repository config redirects git outside the repository"
    # Hooks, fsmonitor and local filter drivers are repository-controlled code
    # paths. Disable them before every action, trusted or not.
    env = safe_env(keys, trusted=False)
    if action in ("push", "pull", "pull-ff", "fetch") and any(FETCH_RISK_RE.match(k) for k in keys):
        return False, "refusing network action: repository config sets unsafe transport or credential options"
    if action in ("push", "pull", "pull-ff", "fetch") and not safe_remote_urls(path, env):
        return False, "refusing network action: unsafe remote URL"
    env["GIT_EDITOR"] = "true"
    env["GIT_MERGE_AUTOEDIT"] = "no"
    if action == "commit":
        message = arg.strip()
        if not message:
            return False, "commit message is empty"
        # safe_env disables repository-local filter drivers, so a repo that
        # relies on its own LFS clean/smudge/process filter would stage raw
        # files as ordinary blobs. Refuse before `git add` touches the index.
        if repo_filter_names(keys):
            return False, "refusing commit: repository-local filter drivers cannot run safely; configure them globally"
        ok, out = action_git(env, path, "add", "-A")
        if not ok:
            return ok, out
        return action_git(env, path, "commit", "-m", message)
    if action == "push":
        ok, _ = action_git(env, path, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}")
        if ok:
            return action_git(env, path, "push")
        ok, branch = action_git(env, path, "symbolic-ref", "--short", "HEAD")
        if not ok:
            return False, "detached HEAD: check out a branch first"
        branch = branch.strip()
        if not valid_branch(branch):
            return False, "invalid branch name"
        ok, remotes_out = action_git(env, path, "remote")
        names = [n for n in remotes_out.split() if valid_remote_name(n)]
        remote = "origin" if "origin" in names else (names[0] if names else "")
        if not remote:
            return False, "no remote to push to"
        return action_git(env, path, "push", "-u", remote, branch)
    if action == "pull":
        return action_git(env, path, "pull", "--no-edit")
    if action == "pull-ff":
        return action_git(env, path, "pull", "--ff-only")
    if action == "fetch":
        return action_git(env, path, "fetch", "--prune", "--no-recurse-submodules")
    if action == "merge":
        if not valid_branch(arg) or not valid_branch(into):
            return False, "invalid branch name"
        ok, current = action_git(env, path, "symbolic-ref", "--short", "HEAD")
        if not ok or current != into:
            return False, "the checked-out branch is now %s, not %s. Refresh and try again." % (
                current if ok else "detached HEAD",
                into,
            )
        return action_git(env, path, "merge", "--no-edit", arg)
    if action == "remote":
        url = arg.strip()
        if not REMOTE_RE.match(url) or ".." in url:
            return False, "use an https://… or git@host:owner/repo.git address"
        ok, names = action_git(env, path, "remote")
        if not ok or names.split():
            return False, "this repo already has a remote"
        return action_git(env, path, "remote", "add", "origin", url)
    if action == "abort":
        return action_git(env, path, "merge", "--abort")
    if action == "switch":
        if not valid_branch(arg) or arg.startswith("-"):
            return False, "invalid branch name"
        return action_git(env, path, "switch", arg)
    if action == "create-branch":
        if not valid_branch(arg) or arg.startswith("-"):
            return False, "invalid branch name"
        return action_git(env, path, "switch", "-c", arg)
    if action == "stash":
        args = ["stash", "push", "-u"]
        if arg.strip():
            args += ["-m", arg.strip()[:160]]
        return action_git(env, path, *args)
    if action == "stash-pop":
        return action_git(env, path, "stash", "pop")
    if action == "stash-list":
        return action_git(env, path, "stash", "list")
    if action == "conflicts":
        ok, out = action_git(env, path, "diff", "--name-only", "--diff-filter=U")
        return ok and bool(out.strip()), out or "No conflicted files"
    if action == "resolve":
        if not REL_PATH_RE.match(arg) or ".." in arg or arg.startswith("-"):
            return False, "invalid file path"
        if into not in ("ours", "theirs"):
            return False, "choose ours or theirs"
        ok, out = action_git(env, path, "checkout", "--" + into, "--", arg)
        if not ok:
            return ok, out
        return action_git(env, path, "add", "--", arg)
    if action == "lfs-track":
        if not PATTERN_RE.match(arg) or arg.startswith("-"):
            return False, "invalid LFS pattern (e.g. *.psd)"
        return action_git(env, path, "lfs", "track", arg)
    if action == "lfs-migrate":
        if not PATTERN_RE.match(arg) or arg.startswith("-"):
            return False, "invalid LFS pattern (e.g. *.psd)"
        if into != "confirm":
            return False, "LFS migrate rewrites history — confirm it explicitly"
        return action_git(env, path, "lfs", "migrate", "import", "--include=" + arg, timeout=300)
    return False, "unknown action"


def with_hint(output):
    for needles, hint in HINTS:
        if any(n in output for n in needles):
            return output + "\n" + hint
    return output


def act_main(argv):
    if len(argv) < 2:
        print(json.dumps({"ok": False, "output": "missing action or path"}))
        return 2
    try:
        ok, out = run_action(argv[0], os.path.abspath(argv[1]), *argv[2:4])
    except subprocess.TimeoutExpired:
        ok, out = False, "timed out"
    out = out[-1200:] if ok else with_hint(out[-1200:])
    print(json.dumps({"ok": ok, "output": out}))
    return 0


def main(argv):
    if not argv:
        return 2
    mode, rest = argv[0], argv[1:]
    if mode == "scan":
        scan_main(rest)
        return 0
    if mode == "act":
        return act_main(rest)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

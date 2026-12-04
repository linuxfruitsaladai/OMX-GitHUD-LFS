import csv
import io
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "backend"))

import github_core  # noqa: E402
import local_git  # noqa: E402
import traffic_board  # noqa: E402


class BackendTests(unittest.TestCase):
    def test_github_core_sanitization(self):
        self.assertEqual(github_core.label("hi\n<script>\x00there"), "hi<script>there")
        self.assertEqual(github_core.github_url("https://github.com/a/b"), "https://github.com/a/b")
        self.assertEqual(github_core.github_url("https://evil.example/a/b"), "")

    def test_local_git_lfs_detection_and_scan(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "lfs-demo"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=repo, check=True)
            (repo / ".gitattributes").write_text("*.bin filter=lfs diff=lfs merge=lfs -text\n", encoding="utf-8")
            (repo / "README.md").write_text("hello\n", encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=repo, check=True)
            subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=repo, check=True)

            info = local_git.inspect(str(repo), fetch=False)
            self.assertTrue(info["usesLfs"])
            self.assertFalse(info["trusted"])
            self.assertEqual(info["name"], "lfs-demo")

            # Verify trust matching by realPath + dev/ino
            trusted_entry = [{"realPath": info["realPath"], "dev": info["dev"], "ino": info["ino"]}]
            trusted_info = local_git.inspect(str(repo), fetch=False, trusted_list=trusted_entry)
            self.assertTrue(trusted_info["trusted"])

    def test_local_git_rejects_hostile_fetch_targets(self):
        self.assertFalse(local_git.valid_branch("--upload-pack=evil"))
        self.assertFalse(local_git.valid_branch("-x"))
        self.assertFalse(local_git.valid_remote_name("--upload-pack=evil"))
        self.assertFalse(local_git.valid_remote_name("-x"))
        self.assertTrue(local_git.valid_branch("feature/x"))
        self.assertTrue(local_git.valid_remote_name("upstream"))

        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=repo, check=True)
            (repo / "f").write_text("x", encoding="utf-8")
            subprocess.run(["git", "add", "f"], cwd=repo, check=True)
            subprocess.run(["git", "commit", "-qm", "init"], cwd=repo, check=True)
            head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()
            (repo / ".git" / "refs" / "heads" / "--upload-pack=evil").write_text(head + "\n", encoding="utf-8")
            (repo / ".git" / "HEAD").write_text("ref: refs/heads/--upload-pack=evil\n", encoding="utf-8")
            ok, message = local_git.run_action("push", str(repo))
            self.assertFalse(ok)
            self.assertIn("invalid branch name", message)

    def test_local_git_remote_validation(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "local"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            ok, msg = local_git.run_action("remote", str(repo), "ext::sh -c id")
            self.assertFalse(ok)
            self.assertIn("https://", msg)

    def test_local_git_safe_remote_urls(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            env = local_git.safe_env(local_git.local_keys(str(repo)), trusted=False)
            subprocess.run(["git", "config", "remote.origin.url", "https://github.com/o/r.git"], cwd=repo, check=True)
            self.assertTrue(local_git.safe_remote_urls(str(repo), env))
            subprocess.run(["git", "config", "remote.origin.pushurl", "ssh://git@github.com/o/r.git"], cwd=repo, check=True)
            self.assertTrue(local_git.safe_remote_urls(str(repo), env))
            for bad in ("file:///tmp/x", "ext::sh -c id", "/tmp/x", "git://github.com/o/r"):
                subprocess.run(["git", "config", "remote.origin.url", bad], cwd=repo, check=True)
                self.assertFalse(local_git.safe_remote_urls(str(repo), env), bad)

    def test_traffic_board_clean_token(self):
        self.assertEqual(traffic_board.clean_token("\x1b[200~ghp_abc123\x1b[201~"), "ghp_abc123")

    def test_traffic_board_tightens_saved_token_before_reading(self):
        with tempfile.TemporaryDirectory() as tmp:
            token_file = Path(tmp) / "token"
            token_file.write_text("ghp_saved\n", encoding="utf-8")
            token_file.chmod(0o644)
            with mock.patch.object(traffic_board, "TOKEN_FILE", token_file), \
                    mock.patch.dict(os.environ, {"GITHUB_TOKEN": ""}):
                self.assertEqual(traffic_board.saved_token(), ("ghp_saved", "file"))
            self.assertEqual(token_file.stat().st_mode & 0o777, 0o600)

    def test_traffic_board_refuses_symlinked_token(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "target"
            target.write_text("ghp_secret\n", encoding="utf-8")
            token_file = Path(tmp) / "token"
            token_file.symlink_to(target)
            with mock.patch.object(traffic_board, "TOKEN_FILE", token_file), \
                    mock.patch.dict(os.environ, {"GITHUB_TOKEN": ""}):
                with self.assertRaises(SystemExit):
                    traffic_board.saved_token()

    def test_failed_log_capture_is_bounded_and_kills_runaway_child(self):
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "gh"
            script.write_text(
                "#!/bin/sh\n"
                "i=0\n"
                "while [ \"$i\" -lt 200000 ]; do\n"
                "  printf 'line %06d\\n' \"$i\"\n"
                "  printf 'err %06d\\n' \"$i\" >&2\n"
                "  i=$((i+1))\n"
                "done\n"
                "sleep 30\n",
                encoding="utf-8",
            )
            script.chmod(0o700)
            proc = subprocess.Popen(
                [str(script)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                bufsize=0,
            )
            started = time.monotonic()
            out, err, truncated = github_core._capture_failed_log(proc, 10, 8192)
            elapsed = time.monotonic() - started
            self.assertTrue(truncated)
            self.assertLessEqual(len(out) + len(err), 8192)
            self.assertIsNotNone(proc.returncode)
            self.assertLess(elapsed, 5)

            sleeper = Path(tmp) / "sleeper"
            sleeper.write_text("#!/bin/sh\nsleep 30\n", encoding="utf-8")
            sleeper.chmod(0o700)
            proc = subprocess.Popen(
                [str(sleeper)],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                bufsize=0,
            )
            with self.assertRaises(subprocess.TimeoutExpired):
                github_core._capture_failed_log(proc, 0.2, 8192)
            self.assertIsNotNone(proc.returncode)

    def test_traffic_history_upserts_without_double_counting(self):
        repos = [
            {"views": {"daily": [{"date": "2026-01-01", "count": 2}]},
             "clones": {"daily": [{"date": "2026-01-01", "count": 1}]}},
            {"views": {"daily": [{"date": "2026-01-01", "count": 3}]},
             "clones": {"daily": [{"date": "2026-01-01", "count": 1}]}},
        ]
        first = traffic_board.merge_history([], repos)
        self.assertEqual(first, [{"date": "2026-01-01", "views": 5, "clones": 2}])
        second = traffic_board.merge_history(first, repos)
        self.assertEqual(second, [{"date": "2026-01-01", "views": 5, "clones": 2}])
        kept = traffic_board.merge_history(
            [{"date": "2026-01-01", "views": 9, "clones": 4}], repos
        )
        self.assertEqual(kept, [{"date": "2026-01-01", "views": 9, "clones": 4}])

    def test_local_git_attribute_reader_rejects_special_files(self):
        if not hasattr(os, "mkfifo"):
            self.skipTest("mkfifo unavailable")
        with tempfile.TemporaryDirectory() as tmp:
            fifo = Path(tmp) / ".gitattributes"
            os.mkfifo(fifo)
            # Run in a child so a regression to a blocking open fails the test
            # instead of hanging the whole suite.
            proc = subprocess.run(
                [sys.executable, "-c", "import sys, local_git; print(local_git.read_bounded_no_follow(sys.argv[1]))", str(fifo)],
                cwd=ROOT / "backend",
                capture_output=True,
                text=True,
                timeout=5,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(proc.stdout.strip(), "")

            target = Path(tmp) / "target"
            target.write_text("filter=lfs\n", encoding="utf-8")
            link = Path(tmp) / "linked-attributes"
            link.symlink_to(target)
            self.assertEqual(local_git.read_bounded_no_follow(str(link)), "")
            self.assertEqual(local_git.read_bounded_no_follow(str(target)), "filter=lfs\n")

    def test_local_git_commit_refuses_repository_local_filters(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "lfs-repo"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=repo, check=True)
            marker = Path(tmp) / "filter-ran"
            subprocess.run(["git", "config", "filter.lfs.clean", "touch " + str(marker)], cwd=repo, check=True)
            subprocess.run(["git", "config", "filter.lfs.required", "true"], cwd=repo, check=True)
            (repo / ".gitattributes").write_text("*.bin filter=lfs diff=lfs merge=lfs -text\n", encoding="utf-8")
            (repo / "data.bin").write_text("payload", encoding="utf-8")

            ok, message = local_git.run_action("commit", str(repo), "init")
            self.assertFalse(ok)
            self.assertIn("filter drivers", message)
            self.assertFalse(marker.exists())
            staged = subprocess.check_output(["git", "diff", "--cached", "--name-only"], cwd=repo, text=True)
            self.assertEqual(staged.strip(), "")

    def test_local_git_fetch_risk_covers_transport_commands(self):
        for key in ("core.sshcommand", "core.gitproxy", "core.askpass", "credential.helper",
                    "http.proxy", "http.https://github.com.proxy", "http.sslverify",
                    "core.SSHCommand", "HTTP.SSLVerify", "REMOTE.origin.UploadPack"):
            self.assertIsNotNone(local_git.FETCH_RISK_RE.match(key), key)
        self.assertIsNone(local_git.FETCH_RISK_RE.match("core.fsmonitor"))
        for key in ("core.worktree", "core.gitdir", "core.attributesFile", "CORE.EXCLUDESFILE"):
            self.assertIsNotNone(local_git.REPO_LAYOUT_RISK_RE.match(key), key)
        self.assertIsNone(local_git.REPO_LAYOUT_RISK_RE.match("core.fsmonitor"))

    def test_local_git_trusted_lfs_cannot_bypass_fetch_guard(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=repo, check=True)
            marker = Path(tmp) / "executed"
            subprocess.run(["git", "config", "core.sshCommand", "touch " + str(marker)], cwd=repo, check=True)
            base = local_git.inspect(str(repo), fetch=False)
            trusted = [{"realPath": base["realPath"], "dev": base["dev"], "ino": base["ino"]}]
            info = local_git.inspect(str(repo), fetch=True, trusted_list=trusted)
            self.assertEqual(info["error"], "fetch skipped: repo config")
            self.assertFalse(marker.exists())
            ok, message = local_git.run_action("push", str(repo))
            self.assertFalse(ok)
            self.assertIn("unsafe transport", message)

    def test_traffic_board_bounds_and_isolates_responses(self):
        class Resp:
            status = 200
            headers = {}

            def __init__(self, body):
                self.body = body

            def read(self, n=-1):
                return self.body[:n] if n >= 0 else self.body

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

        class Opener:
            def __init__(self, body=b"{}"):
                self.body = body

            def open(self, req, timeout=30):
                return Resp(self.body)

        gh = traffic_board.GitHub("ghp_test")
        with mock.patch.object(traffic_board.urllib.request, "build_opener", return_value=Opener(b"x" * (traffic_board.MAX_RESPONSE + 1))):
            status, _, body = gh._send(mock.Mock())
        self.assertEqual(status, 413)
        self.assertIn(b"response too large", body)

        redirect = traffic_board.urllib.error.HTTPError(
            "https://api.github.com/user", 302, "Found", {}, io.BytesIO(b"moved"))
        with mock.patch.object(traffic_board.urllib.request, "build_opener", return_value=mock.Mock(open=mock.Mock(side_effect=redirect))):
            status, _, _ = gh._send(mock.Mock())
        self.assertEqual(status, 302)

    def test_traffic_board_image_signature_check(self):
        self.assertEqual(traffic_board.image_kind(b"\x89PNG\r\n\x1a\nrest"), "png")
        self.assertEqual(traffic_board.image_kind(b"\xff\xd8\xffrest"), "jpg")
        self.assertEqual(traffic_board.image_kind(b"GIF89arest"), "gif")
        self.assertEqual(traffic_board.image_kind(b"RIFFxxxxWEBPrest"), "webp")
        self.assertEqual(traffic_board.image_kind(b"<svg onload=alert(1)>"), "")
        self.assertFalse(traffic_board.SAFE_REPO_RE.match("../secret"))
        self.assertFalse(traffic_board.REL_PATH_RE.match("../../etc/passwd"))
        self.assertTrue(traffic_board.REL_PATH_RE.match("assets/preview.png"))

    def test_traffic_board_thumb_cache_is_scoped_to_owner_and_mode(self):
        auth = traffic_board.thumb_paths("alice", "demo", "auth")
        public = traffic_board.thumb_paths("alice", "demo", "public")
        other = traffic_board.thumb_paths("bob", "demo", "public")
        self.assertIsNotNone(auth)
        self.assertIsNotNone(public)
        self.assertIsNotNone(other)
        self.assertNotEqual(auth[0], public[0])
        self.assertNotEqual(public[0], other[0])
        # 'a-b'/'c' and 'a'/'b-c' must not share one cache entry.
        self.assertNotEqual(traffic_board.thumb_paths("a-b", "c", "auth")[0],
                            traffic_board.thumb_paths("a", "b-c", "auth")[0])
        self.assertIsNone(traffic_board.thumb_paths("..", "demo", "public"))
        self.assertIsNone(traffic_board.thumb_paths("alice", "demo", "other"))

        class Gh:
            def __init__(self, status):
                self.status = status

            def get_raw(self, path, etag=None):
                return self.status, (b"x" if self.status == 200 else None), None

        with tempfile.TemporaryDirectory() as tmp:
            with mock.patch.object(traffic_board, "THUMB_DIR", Path(tmp)), \
                    mock.patch.object(traffic_board, "MAGICK", "magick"):
                auth_webp, _, auth_path = traffic_board.thumb_paths("alice", "demo", "auth")
                auth_webp.write_bytes(b"private thumb")
                auth_path.write_text("preview.png", encoding="utf-8")
                # A denied auth fetch must not return the stale auth cache.
                self.assertIsNone(traffic_board.fetch_thumb(Gh(404), "alice", "demo", False, "auth"))
                # A failed public fetch must not fall back to the auth cache.
                with mock.patch.object(traffic_board, "discover_image", return_value=None):
                    self.assertIsNone(traffic_board.fetch_thumb(Gh(404), "alice", "demo", False, "public"))
                public_webp = traffic_board.thumb_paths("alice", "demo", "public")[0]
                public_webp.write_bytes(b"public thumb")
                self.assertTrue(traffic_board.fetch_thumb(Gh(304), "alice", "demo", False, "public").startswith("data:image/webp;base64,"))

    def test_traffic_board_csv_neutralizes_formulas(self):
        data = {"repos": [{"name": "=cmd|' /C calc'!A0", "private": False, "stars": 1,
                           "views": {"count": 1}, "clones": {"count": 0},
                           "referrers": [{"referrer": "+SUM(1,1)", "count": 1}],
                           "paths": [{"path": "@evil", "count": 1}]}]}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "out.csv"
            traffic_board.export_data(data, path, "csv")
            with path.open(encoding="utf-8") as handle:
                rows = list(csv.reader(handle))
            self.assertEqual(path.stat().st_mode & 0o077, 0)
            js = Path(tmp) / "out.json"
            traffic_board.export_data(data, js, "json")
            self.assertEqual(js.stat().st_mode & 0o077, 0)
        self.assertTrue(rows[1][0].startswith("'="))
        self.assertTrue(rows[1][5].startswith("'+"))
        self.assertTrue(rows[1][6].startswith("'@"))
        self.assertEqual(traffic_board.csv_cell("  \t=cmd"), "'  \t=cmd")
        self.assertEqual(traffic_board.csv_cell("line\r\nbreak"), "line  break")

    def test_traffic_board_public_report_omits_private_history(self):
        public_history = [{"date": "2026-01-01", "views": 2, "clones": 1}]
        all_history = [{"date": "2026-01-01", "views": 9, "clones": 4}]
        snapshot = {
            "ok": True,
            "user": "alice",
            "generated": "2026-01-02T03:04:05Z",
            "window_days": 14,
            "history": all_history,
            "historyPublic": public_history,
            "budget": {},
            "repos": [
                {"name": "public", "private": False, "stars": 1,
                 "views": {"count": 1, "uniques": 1, "daily": []},
                 "clones": {"count": 0, "uniques": 0, "daily": []},
                 "referrers": [], "paths": []},
                {"name": "secret", "private": True, "stars": 2,
                 "views": {"count": 3, "uniques": 3, "daily": []},
                 "clones": {"count": 0, "uniques": 0, "daily": []},
                 "referrers": [], "paths": []},
            ],
        }
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "snapshot.json"
            path.write_text(json.dumps(snapshot), encoding="utf-8")
            public = traffic_board.panel_report(path)
            self.assertEqual([r["name"] for r in public["repos"]], ["public"])
            self.assertEqual(public["history"], public_history)
            full = traffic_board.panel_report(path, include_private=True)
            self.assertEqual([r["name"] for r in full["repos"]], ["public", "secret"])
            self.assertEqual(full["history"], all_history)

            snapshot["historyPublic"] = []
            snapshot["user"] = '\"><img src=x onerror=alert(1)>'
            path.write_text(json.dumps(snapshot), encoding="utf-8")
            unsafe = traffic_board.panel_report(path)
            self.assertEqual(unsafe["user"], "")
            self.assertEqual(unsafe["history"], [])

    def test_traffic_board_save_token_refuses_symlinked_config_dir(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            real = root / "real"
            real.mkdir()
            link = root / "config"
            link.symlink_to(real, target_is_directory=True)
            with mock.patch.object(traffic_board, "CONFIG_DIR", link):
                with self.assertRaises(SystemExit):
                    traffic_board._save_token("ghp_secret")
            self.assertFalse((real / "token").exists())

    def test_traffic_board_save_token_tightens_existing_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            config_dir = Path(tmp) / "config"
            config_dir.mkdir()
            token_file = config_dir / "token"
            token_file.write_text("old\n", encoding="utf-8")
            token_file.chmod(0o644)
            with mock.patch.object(traffic_board, "CONFIG_DIR", config_dir), \
                    mock.patch.object(traffic_board, "TOKEN_FILE", token_file), \
                    mock.patch.object(traffic_board, "saved_token", return_value=("", "")), \
                    mock.patch("getpass.getpass", return_value="ghp_new"):
                self.assertEqual(traffic_board.load_token(save=True), ("ghp_new", "prompt"))
            self.assertEqual(token_file.read_text(encoding="utf-8"), "ghp_new\n")
            self.assertEqual(token_file.stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()

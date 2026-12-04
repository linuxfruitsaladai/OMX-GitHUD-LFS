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

    def test_local_git_remote_validation(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "local"
            repo.mkdir()
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            ok, msg = local_git.run_action("remote", str(repo), "ext::sh -c id")
            self.assertFalse(ok)
            self.assertIn("https://", msg)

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

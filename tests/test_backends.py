import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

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


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Exercise release updates without git/network writes. Run with python3 -m unittest discover -s scripts/tests."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


class ReleaseTests(unittest.TestCase):
    def run_release(self, ref="refs/heads/main", exists=True, failure=""):
        source = (Path(__file__).resolve().parents[1] / "ci.sh").read_text()
        functions = "\n".join(re.search(r"^" + name + r"\(\) \{.*?^\}", source, re.M | re.S).group()
                              for name in ["release_tag", "publish_release"])
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / "out").mkdir()
            (root / "out/build-info.txt").write_text("test build")
            mock = root / "mock"
            mock.write_text('''#!/usr/bin/env python3
import json, os, sys
name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
with open(os.environ["CALLS"], "a") as f: f.write(json.dumps([name] + args) + "\\n")
failure = os.environ["FAILURE"]
if failure == "tag" and name == "git": sys.exit(1)
if name == "gh":
    if args[:2] == ["release", "view"]:
        if "--json" in args: print("TermAI-old.ipa\\nTermAI-new.ipa\\nTermAI-unsigned.ipa\\nbuild-info.txt\\nscreen.png")
        elif os.environ["EXISTS"] == "0": sys.exit(1)
    if len(args) > 1 and args[1] == failure: sys.exit(1)
''')
            mock.chmod(0o755)
            for name in ["git", "gh"]:
                (root / name).symlink_to(mock)
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"], CALLS=str(root / "calls"),
                       FAILURE=failure, EXISTS="1" if exists else "0", GITHUB_REF=ref,
                       GITHUB_SHA="abcdef012345", GITHUB_REPOSITORY="test/repository")
            script = '''set -uo pipefail
on_main() { [ "$GITHUB_REF" = refs/heads/main ]; }
short_sha() { echo abcdef0; }
fail() { echo "$*" >&2; exit 1; }
APP_VERSION=0.7; APP_BUILD=123; IPA_NAME=TermAI-new.ipa
'''
            result = subprocess.run(["bash", "-c", script + functions + "\npublish_release"],
                                    cwd=root, env=env, capture_output=True, text=True)
            calls = [json.loads(line) for line in (root / "calls").read_text().splitlines()] if (root / "calls").exists() else []
            return result, calls

    def test_existing_release_uploads_before_retiring_only_stale_ipa(self):
        result, calls = self.run_release()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[0], ["git", "push", "-f", "origin", "abcdef012345:refs/tags/latest"])
        operations = [c[2] for c in calls if c[0] == "gh"]
        self.assertEqual(operations, ["view", "upload", "edit", "view", "delete-asset"])
        deletion = next(c for c in calls if c[0:3] == ["gh", "release", "delete-asset"])
        self.assertEqual(deletion[3:5], ["latest", "TermAI-old.ipa"])
        self.assertIn("--clobber", next(c for c in calls if "upload" in c))
        self.assertFalse(any(c[0:3] == ["gh", "release", "delete"] for c in calls))

    def test_missing_release_is_created_without_deleting_anything(self):
        result, calls = self.run_release(exists=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([c[2] for c in calls if c[0] == "gh"], ["view", "create"])
        self.assertIn("--prerelease", calls[-1])

    def test_branch_preview_is_updated_in_place(self):
        result, calls = self.run_release(ref="refs/heads/feature/safe-releases")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[0][-1], "abcdef012345:refs/tags/preview-feature-safe-releases")
        for call in calls[1:]:
            self.assertEqual(call[3], "preview-feature-safe-releases")

    def test_new_branch_preview_is_created_as_prerelease(self):
        result, calls = self.run_release(ref="refs/heads/termai-0.7", exists=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls[-1][3], "preview-termai-0.7")
        self.assertIn("--prerelease", calls[-1])

    def test_failed_upload_or_edit_never_deletes_existing_assets(self):
        for failure in ["upload", "edit"]:
            with self.subTest(failure=failure):
                result, calls = self.run_release(failure=failure)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any("delete-asset" in c or "delete" in c for c in calls))

    def test_failed_tag_update_does_not_touch_release(self):
        result, calls = self.run_release(failure="tag")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(len(calls), 1)

    def test_nonbranch_refs_do_not_publish(self):
        result, calls = self.run_release(ref="refs/pull/42/merge")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, [])


if __name__ == "__main__":
    unittest.main()

"""tools/stremio.sh judges its arguments before anything reaches the TV.

The dock command builds a config.json the launcher accepts (themes/README.md's dock keys) and hands
it to tools/theme.sh; a wrong package name or an empty list must refuse before that. addons --list
prints the known manifests without touching the TV; the help and the argument count refuse the same
way every other tool here does. The TV-facing paths (install, launch, the am start calls) need a
reach TV and belong to a manual run - none of that is faked here.

Run from the repository root: python3 -m unittest discover -s tests -v
"""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
STREMIO = ROOT / "tools" / "stremio.sh"


class ScriptPresenceTest(unittest.TestCase):
    def test_script_and_doc_are_here(self):
        self.assertTrue(STREMIO.is_file())
        self.assertTrue((ROOT / "docs" / "STREMIO.md").is_file())


class ArgumentJudgementTest(unittest.TestCase):
    """Paths that refuse before the venv, the TV or theme.sh are ever touched."""

    def run_stremio(self, *args, env_tv_host=None):
        env = dict(path=str(Path.home()), LANG="C")
        if env_tv_host is not None:
            env["TV_HOST"] = env_tv_host
        return subprocess.run(
            ["bash", str(STREMIO), *args],
            capture_output=True,
            text=True,
            timeout=30,
            env=env,
        )

    def test_no_command_prints_usage_and_refuses(self):
        r = self.run_stremio()
        self.assertEqual(r.returncode, 2)
        self.assertIn("Commands:", r.stdout)
        self.assertIn("tools/stremio.sh", r.stdout)

    def test_help_flag_exits_zero(self):
        r = self.run_stremio("--help")
        self.assertEqual(r.returncode, 0)
        self.assertIn("Usage:", r.stdout)

    def test_unknown_command_names_itself(self):
        r = self.run_stremio("upstream")
        self.assertEqual(r.returncode, 2)
        self.assertIn("upstream", r.stderr)
        self.assertIn("Commande inconnue", r.stderr)

    def test_missing_tv_host_is_named_before_anything_runs(self):
        # status needs the TV, but a TV_HOST-less run must say what is missing, not try.
        r = self.run_stremio("status")
        self.assertEqual(r.returncode, 2)
        self.assertIn("TV_HOST", r.stderr)

    def test_two_words_after_the_command_are_refused(self):
        r = self.run_stremio("addons", "--list", "extra", env_tv_host="192.0.2.1")
        self.assertEqual(r.returncode, 2)
        self.assertIn("Nothing was sent to the TV", r.stderr)


class NoTvNeededPathsTest(unittest.TestCase):
    """A fake venv python stands in for the interpreter, so addons --list reads without a TV."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name) / "repo"
        self.tools = self.repo / "tools"
        self.tools.mkdir(parents=True)
        self.venv_bin = self.tools / "venv" / "bin"
        self.venv_bin.mkdir(parents=True)
        shutil.copy2(ROOT / "tools" / "stremio.sh", self.tools / "stremio.sh")
        fake = self.venv_bin / "python"
        fake.write_text("#!/bin/sh\necho fake-python-does-not-talk-to-a-tv \"$@\"\n")
        fake.chmod(0o755)

    def tearDown(self):
        self.tmp.cleanup()

    def run_in_repo(self, *args):
        env = dict(LANG="C", HOME=str(Path.home()))
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        return subprocess.run(
            ["bash", str(self.repo / "tools" / "stremio.sh"), *args],
            capture_output=True,
            text=True,
            cwd=self.repo,
            timeout=30,
            env={**env, "TV_HOST": "192.0.2.1"},
        )

    def test_addons_list_prints_the_known_manifests_without_touching_the_tv(self):
        r = self.run_in_repo("addons", "--list")
        self.assertEqual(r.returncode, 0)
        for name in ("torrentio", "cinemeta", "opensubtitles", "trakt", "watchhub"):
            self.assertIn(name, r.stdout)
        self.assertNotIn("fake-python-does-not-talk-to-a-tv", r.stdout)

    def test_addons_alone_lists_then_says_usage(self):
        r = self.run_in_repo("addons")
        self.assertEqual(r.returncode, 2)
        self.assertIn("manifest.json", r.stdout)

    def test_unknown_addon_name_refuses(self):
        r = self.run_in_repo("addons", "spookystream")
        self.assertEqual(r.returncode, 2)
        self.assertIn("spookystream", r.stderr)


class DockJsonTest(unittest.TestCase):
    """dock: a correct list becomes a merged overlay config.json handed to theme.sh."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.work = Path(self.tmp.name) / "repo"
        self.tools = self.work / "tools"
        self.tools.mkdir(parents=True)
        self.venv_bin = self.tools / "venv" / "bin"
        self.venv_bin.mkdir(parents=True)
        shutil.copy2(ROOT / "tools" / "stremio.sh", self.tools / "stremio.sh")
        (self.venv_bin / "python").write_text("#!/bin/sh\nexit 0\n")
        (self.venv_bin / "python").chmod(0o755)
        # theme.sh stand-in: park the folder it was given, succeed like a pushed theme does.
        self.out = self.work / "captured-config.json"
        theme_sh = self.tools / "theme.sh"
        theme_sh.write_text(
            '#!/usr/bin/env bash\n'
            'set -euo pipefail\n'
            f'cp "$1/config.json" "{self.out}"\n'
            'echo "theme pushed"\n'
        )
        theme_sh.chmod(0o755)

    def tearDown(self):
        self.tmp.cleanup()

    def run_dock(self, *args):
        env = {
            "LANG": "C",
            "HOME": str(Path.home()),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TV_HOST": "192.0.2.1",
        }
        return subprocess.run(
            ["bash", str(self.work / "tools" / "stremio.sh"), "dock", *args],
            capture_output=True,
            text=True,
            cwd=self.work,
            timeout=30,
            env=env,
        )

    def test_default_pins_stremio_first_and_fills_the_rest_from_the_grid(self):
        r = self.run_dock()
        self.assertEqual(r.returncode, 0, r.stderr)
        cfg = __import__("json").loads(self.out.read_text())
        self.assertEqual(cfg["dock_apps"][0], "com.stremio.one")
        self.assertTrue(cfg["fill_dock"])

    def test_extra_packages_keep_their_order_after_stremio(self):
        r = self.run_dock("org.videolan.vlc,kodi.kodi")
        self.assertEqual(r.returncode, 0, r.stderr)
        cfg = __import__("json").loads(self.out.read_text())
        self.assertEqual(
            cfg["dock_apps"],
            ["com.stremio.one", "org.videolan.vlc", "kodi.kodi"],
        )

    def test_invalid_package_refuses_before_theme_sh_runs(self):
        r = self.run_dock("com.stremio.one;rm")
        self.assertEqual(r.returncode, 2)
        self.assertFalse(self.out.exists())
        self.assertIn("invalid", r.stderr.lower())

    def test_empty_package_word_refuses(self):
        r = self.run_dock(",")
        self.assertEqual(r.returncode, 2)
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()

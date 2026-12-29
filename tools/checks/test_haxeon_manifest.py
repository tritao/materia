#!/usr/bin/env python3
"""Unit tests for tools/checks/haxeon_manifest.py."""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from haxeon_manifest import expand, is_project, load_manifest, workspace_packages  # noqa: E402


class HaxeonManifestTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()

    def write(self, files: dict[str, str]) -> None:
        for path, text in files.items():
            target = self.root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")

    def packages(self) -> dict[str, str]:
        found = workspace_packages(self.root / "test.workspace.toml")
        return {name: directory.relative_to(self.root).as_posix() for name, directory in found.items()}

    def test_short_forms_are_written_out(self) -> None:
        self.assertEqual(expand({"name": "a", "dependencies": ["b"]}),
                         {"package": {"name": "a"}, "dependencies": {"b": {"workspace": True}}})
        self.assertEqual(expand({"dependencies": {"b": "workspace", "c": {"path": "../c"}}})["dependencies"],
                         {"b": {"workspace": True}, "c": {"path": "../c"}})

    def test_a_manifest_inherits_the_defaults_of_the_nearest_workspace(self) -> None:
        self.write({
            "test.workspace.toml": '[defaults]\nclosureParameters = "escaping"\n',
            "sdk/sdk.workspace.toml": '[defaults]\nclosureParameters = "borrowed"\n',
            "sdk/a/haxeon.toml": 'rootPackage = "a"\n',
            "sdk/b/haxeon.toml": 'closureParameters = "escaping"\n',
        })
        self.assertEqual(load_manifest(self.root / "sdk/a")["closureParameters"], "borrowed")
        self.assertEqual(load_manifest(self.root / "sdk/a")["package"]["name"], "a")
        self.assertEqual(load_manifest(self.root / "sdk/b")["closureParameters"], "escaping")

    def test_members_find_libraries_and_dependencies_go_first(self) -> None:
        self.write({
            "test.workspace.toml": 'members = ["kits/**", "tools/*"]\nexclude = ["**/vendor/**", "kits/old/**"]\n'
                                   '[dependencies]\nchosen = { path = "tools/program" }\n',
            "kits/a/haxeon.toml": 'name = "kit-a"\n',
            "kits/a/ui/haxeon.toml": "",
            "kits/a/tests/haxeon.toml": "",
            "kits/a/tests/support/haxeon.toml": 'name = "a-testing"\n',
            "kits/a/vendor/x/haxeon.toml": 'name = "x"\n',
            "kits/a/build/y/haxeon.toml": 'name = "y"\n',
            "kits/old/haxeon.toml": 'name = "old"\n',
            "kits/other/haxeon.toml": 'name = "chosen"\n',
            "tools/program/haxeon.toml": 'name = "chosen"\nentry = "Main"\n',
            "tools/deep/er/haxeon.toml": 'name = "deeper"\n',
        })
        self.assertEqual(self.packages(), {
            "a-testing": "kits/a/tests/support", "chosen": "tools/program", "kit-a": "kits/a", "ui": "kits/a/ui"})

    def test_two_members_of_one_name_are_an_error(self) -> None:
        self.write({"test.workspace.toml": 'members = ["*"]\n', "a/haxeon.toml": 'name = "x"\n', "b/haxeon.toml": 'name = "x"\n'})
        with self.assertRaisesRegex(ValueError, 'two members named "x"'):
            self.packages()

    def test_is_project(self) -> None:
        for manifest in ({"entry": "Main"}, {"package": {}}, {"name": "a"}):
            self.assertTrue(is_project(manifest))
        self.assertFalse(is_project({"target": "host"}))
        self.assertFalse(is_project([]))


if __name__ == "__main__":
    unittest.main()

"""Unit tests for check-project-source-dependencies.py."""

import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    "check_project_source_dependencies",
    Path(__file__).with_name("check-project-source-dependencies.py"),
)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


class ProjectSourceDependenciesTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.repo = Path(self.temporary.name)
        self.app_dir = self.repo / "app"
        (self.app_dir / "tests/project-source").mkdir(parents=True)
        (self.repo / "materia.workspace.toml").write_text(
            '[dependencies]\napp = { path = "app" }\n',
            encoding="utf-8",
        )
        (self.app_dir / "tests/project-source/haxeon.toml").write_text(
            '[dependencies]\napp = { workspace = true }\n',
            encoding="utf-8",
        )

    def test_passes_when_project_source_inherits_app_via_workspace(self):
        checker.check_all(self.app_dir)

    def test_passes_when_project_source_uses_the_short_form(self):
        (self.app_dir / "tests/project-source/haxeon.toml").write_text('dependencies = ["app"]\n', encoding="utf-8")
        checker.check_all(self.app_dir)

    def test_passes_when_project_source_inherits_app_via_path(self):
        (self.app_dir / "tests/project-source/haxeon.toml").write_text(
            '[dependencies]\napp = { path = "../.." }\n',
            encoding="utf-8",
        )
        checker.check_all(self.app_dir)

    def test_rejects_project_source_not_inheriting_app(self):
        (self.app_dir / "tests/project-source/haxeon.toml").write_text(
            '[dependencies]\napp = { path = "../other" }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, "inherit the app package"):
            checker.check_project_source_dependencies(self.app_dir)

    def test_real_repo_manifests_pass(self):
        checker.check_all(Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    unittest.main()

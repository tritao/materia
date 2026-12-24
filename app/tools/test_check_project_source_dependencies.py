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


class ProjectSourceAndLiveDependenciesTests(unittest.TestCase):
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
        (self.app_dir / "haxeon.toml").write_text(
            'entry = "app.Main"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n'
            'spatialkit = { workspace = true }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt", "${workspace}/a.rs"], libraries = ["nativekit"] }\n',
            encoding="utf-8",
        )
        (self.app_dir / "haxeon.live.toml").write_text(
            'entry = "app.DevEntry"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n'
            'spatialkit = { workspace = true }\n'
            'dev-only = { workspace = true }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt", "${workspace}/a.rs"], libraries = ["nativekit"] }\n',
            encoding="utf-8",
        )

    def test_passes_when_project_source_and_live_manifest_match(self):
        checker.check_all(self.app_dir)

    def test_rejects_project_source_not_inheriting_app(self):
        (self.app_dir / "tests/project-source/haxeon.toml").write_text(
            '[dependencies]\napp = { path = "../other" }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, "inherit the app package"):
            checker.check_project_source_dependencies(self.app_dir)

    def test_rejects_missing_live_dependency(self):
        (self.app_dir / "haxeon.live.toml").write_text(
            'entry = "app.DevEntry"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt", "${workspace}/a.rs"], libraries = ["nativekit"] }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, r"missing dependencies.*spatialkit"):
            checker.check_live_manifest_dependencies(self.app_dir)

    def test_rejects_mismatched_live_dependency_spec(self):
        (self.app_dir / "haxeon.live.toml").write_text(
            'entry = "app.DevEntry"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n'
            'spatialkit = { path = "../core/spatialkit" }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt", "${workspace}/a.rs"], libraries = ["nativekit"] }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, r"mismatched dependencies.*spatialkit"):
            checker.check_live_manifest_dependencies(self.app_dir)

    def test_rejects_missing_live_native_input(self):
        (self.app_dir / "haxeon.live.toml").write_text(
            'entry = "app.DevEntry"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n'
            'spatialkit = { workspace = true }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt"], libraries = ["nativekit"] }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, r"missing native\.cmake\.inputs.*\$\{workspace\}/a\.rs"):
            checker.check_live_manifest_dependencies(self.app_dir)

    def test_rejects_missing_live_native_library(self):
        (self.app_dir / "haxeon.live.toml").write_text(
            'entry = "app.DevEntry"\n\n'
            '[dependencies]\n'
            'archkit = { workspace = true }\n'
            'spatialkit = { workspace = true }\n\n'
            '[native]\n'
            'cmake = { inputs = ["native/CMakeLists.txt", "${workspace}/a.rs"], libraries = [] }\n',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(SystemExit, r"missing native\.cmake\.libraries.*nativekit"):
            checker.check_live_manifest_dependencies(self.app_dir)

    def test_real_repo_manifests_pass(self):
        checker.check_all(Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    unittest.main()

"""How haxeon runs a project's program, for the checkout's Python tools.

`haxeon run --launch-plan` builds a project and, instead of running it, writes how: the command, its arguments (for a
console program, the module the VM runs), the directory and the variables to set, among them the library path that finds
the program's native libraries. A tool that runs the program its own way (under a profiler, with a module built earlier,
many times with other arguments) starts from the plan instead of finding libraries itself.
"""
from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HAXEON = ROOT / "haxeon/scripts/haxeon"


class LaunchPlan:
    """A plan's command, arguments, directory, module (`program`), the variables it sets, the directories the program
    loads libraries from (in search order) and its identity (the digest of what runs)."""

    def __init__(self, command: str, arguments: list[str], cwd: str, program: str, variables: dict[str, str],
                 library_directories: list[str], identity: str):
        self.command = command
        self.arguments = arguments
        self.cwd = cwd
        self.program = program
        self.variables = variables
        self.library_directories = library_directories
        self.identity = identity

    def environment(self, base: dict[str, str] | None = None) -> dict[str, str]:
        """`base` (this process's environment by default) with the plan's variables set over it."""
        result = dict(os.environ if base is None else base)
        result.update(self.variables)
        return result

    def library(self, name: str) -> Path:
        """The shared library file `name` the program loads: the first of the plan's library directories that has it."""
        for directory in self.library_directories:
            candidate = Path(directory) / name
            if candidate.is_file():
                return candidate.resolve()
        raise FileNotFoundError(f"{name} is in none of the plan's library directories")

    def command_line(self) -> list[str]:
        """The command and its arguments, as planned."""
        return [self.command, *self.arguments]

    def with_module(self, module: Path | str) -> list[str]:
        """The command line that runs `module` (a module built earlier from the same project) on the plan's VM. Only a
        console program names its module; an app's runner finds its own."""
        if self.program not in self.arguments:
            raise ValueError(f"{self.command} runs its own module; plan a console program to run another")
        return [self.command, *[str(module) if argument == self.program else argument for argument in self.arguments]]


def launch_plan(project: Path | str, *, log=None, extra: list[str] | None = None,
                keep: Path | str | None = None) -> LaunchPlan:
    """Builds `project` (a directory or a manifest file) and reads its launch plan. Build output goes to `log`. With
    `keep`, the plan stays in that file, so later runs can start the same build with `read_launch_plan` and not build."""
    with tempfile.TemporaryDirectory(prefix="materia-launch-plan-") as directory:
        plan_file = Path(keep) if keep is not None else Path(directory) / "plan.json"
        command = [str(HAXEON), "run", "--project", str(project), "--launch-plan", str(plan_file), *(extra or [])]
        result = subprocess.run(command, cwd=ROOT, stdout=log or subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if result.returncode:
            details = "" if log is not None else result.stdout[-4000:]
            raise RuntimeError(f"haxeon could not build {project} (exit {result.returncode})\n{details}")
        return read_launch_plan(plan_file)


def read_launch_plan(path: Path | str) -> LaunchPlan:
    """A launch plan `haxeon run --launch-plan` wrote earlier: runs it starts use that build, as it was."""
    plan = json.loads(Path(path).read_text())
    return LaunchPlan(plan["command"], list(plan["arguments"]), plan["cwd"], plan["program"],
                      {name: str(value) for name, value in plan["environment"].items()},
                      list(plan["libraryDirectories"]), plan["identity"])

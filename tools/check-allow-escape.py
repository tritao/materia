#!/usr/bin/env python3
"""Keep `@:allow(...)` out of production code: use `internal` visibility and `package.friends` instead.

Counts `@:allow(...)` annotations in the kits', app's, machines' and tools' Haxe sources (ignoring comments and
string literals, and leaving out tests and examples). ALLOWED lists the only files that may have any, each with its
exact ceiling: a file may never exceed its ceiling, and whenever a file sheds annotations its ceiling here must be
tightened to match.

Usage: tools/check-allow-escape.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KITS = ('core', 'aec', 'manufacturing', 'robotics', 'sim', 'app/src', 'app/core/src', 'machines', 'tools')
EXCLUDED_PARTS = {'tests', 'examples', 'build', 'out', 'vendor', 'third_party', 'node_modules', '.git'}
COMMENTS_AND_STRINGS = re.compile(
    r'//[^\n]*'
    r'|/\*[\s\S]*?\*/'
    r'|"(?:\\.|[^"\\])*"'
    r"|'(?:\\.|[^'\\])*'"
)
ALLOW_ESCAPE = re.compile(r'@:allow\s*\(')
ALLOWED: dict[str, int] = {
    'robotics/motionkit/robot/src/motionkit/robot/CollisionPlannerSpace.hx': 1,
    'robotics/motionkit/robot/src/motionkit/robot/PathExecutionContext.hx': 1,
    'robotics/motionkit/robot/src/motionkit/robot/PlanCheck.hx': 1,
    'robotics/motionkit/robot/src/motionkit/robot/PlanCheckHistory.hx': 1,
    'robotics/motionkit/robot/src/motionkit/robot/ProgramCompilation.hx': 2,
    'robotics/motionkit/robot/src/motionkit/robot/ProgramCompiler.hx': 5,
    'robotics/motionkit/robot/src/motionkit/robot/ProgramPlanner.hx': 1,
    'robotics/motionkit/robot/src/motionkit/robot/TimedMotionBuffer.hx': 1,
    'robotics/motionkit/src/motionkit/planner/PathTimingSnapshot.hx': 1,
    'robotics/motionkit/src/motionkit/planner/PathTimingSource.hx': 1,
    'robotics/motionkit/src/motionkit/planner/PathTimingStream.hx': 5,
    'robotics/motionkit/src/motionkit/planner/SimplePathTiming.hx': 2,
    'robotics/motionkit/src/motionkit/planner/TimedPath.hx': 1,
    'robotics/motionkit/src/motionkit/trajectory/Trajectory.hx': 4,
    'robotics/processkit/session/src/processkit/session/MissionPerception.hx': 6,
    'robotics/robotkit/autonomy/src/robotkit/manipulation/FasteningEvidence.hx': 1,
    'robotics/robotkit/core/src/robotkit/behavior/RobotContext.hx': 1,
    'robotics/robotkit/core/src/robotkit/behavior/WorldBehaviorContext.hx': 1,
    'robotics/robotkit/core/src/robotkit/core/ImmutableFloatArray.hx': 4,
    'robotics/robotkit/core/src/robotkit/core/ImmutableSensorArray.hx': 2,
    'robotics/robotkit/core/src/robotkit/model/RobotModel.hx': 1,
    'robotics/robotkit/core/src/robotkit/runtime/RobotRuntimeJointBlueprint.hx': 1,
    'robotics/robotkit/core/src/robotkit/runtime/RobotRuntimeLinkBlueprint.hx': 1,
    'robotics/robotkit/core/src/robotkit/runtime/RobotRuntimeProfileCompiler.hx': 2,
    'robotics/robotkit/core/src/robotkit/runtime/RobotRuntimeValidator.hx': 1,
    'robotics/robotkit/core/src/robotkit/runtime/RobotSnapshot.hx': 2,
    'robotics/robotkit/core/src/robotkit/tool/ToolRuntime.hx': 4,
    'robotics/robotkit/remote/src/robotkit/auth/AuthPrincipal.hx': 1,
    'robotics/robotkit/robotd/src/RobotServer.hx': 1,
    'robotics/robotkit/robotd/src/RobotServerAuth.hx': 1,
    'robotics/robotkit/robotd/src/RobotServerCommands.hx': 1,
    'robotics/robotkit/robotd/src/RobotServerTelemetry.hx': 1,
    'robotics/robotkit/sim/src/robotkit/simulation/SimulatedHomingSides.hx': 1,
    'robotics/robotkit/sim/src/robotkit/simulation/Simulation.hx': 3,
    'robotics/robotkit/sim/src/robotkit/simulation/SimulationAttachments.hx': 1,
    'robotics/robotkit/sim/src/robotkit/simulation/SimulationDriveControl.hx': 1,
    'robotics/robotkit/sim/src/robotkit/simulation/SimulationPresentationSnapshot.hx': 1,
    'robotics/robotkit/sim/src/robotkit/simulation/SimulationRobotDescBuilder.hx': 3,
    'sim/animkit/viewer/src/viewer/SceneViewport.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/Body.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/BodyState.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/Joint.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/JointState.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SceneChanges.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/Shape.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimActor.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimFixedJoint.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimFrame.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimInertialProperties.hx': 2,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimObject.hx': 3,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimSession.hx': 5,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimShape.hx': 2,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimSnapshot.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimWorld.hx': 5,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/SimulationModelLayers.hx': 1,
    'sim/simkit/sim_core/bindings/src/nativekit/sim/StepResult.hx': 1,
}


def strip_comments_and_strings(source: str) -> str:
    return COMMENTS_AND_STRINGS.sub(' ', source)


def count_in_source(source: str) -> int:
    return len(ALLOW_ESCAPE.findall(strip_comments_and_strings(source)))


def counts(root: Path = ROOT) -> dict[str, int]:
    result = {}
    for kit in KITS:
        kit_dir = root / kit
        if not kit_dir.exists():
            continue
        for path in sorted(kit_dir.rglob('*.hx')):
            relative = path.relative_to(root)
            if EXCLUDED_PARTS & set(relative.parts):
                continue
            found = count_in_source(path.read_text(encoding='utf-8'))
            if found:
                result[relative.as_posix()] = found
    return result


def main(root: Path = ROOT, allowed: dict[str, int] | None = None) -> int:
    ceilings = ALLOWED if allowed is None else allowed
    current = counts(root)
    grown = [
        f'{path}: {count} (ceiling {ceilings.get(path, 0)})'
        for path, count in sorted(current.items())
        if count > ceilings.get(path, 0)
    ]
    if grown:
        print('Production code must not add @:allow(...); use `internal` visibility and `package.friends`:')
        for line in grown:
            print('  ' + line)
        return 1
    tighten = [
        f'{path}: {current.get(path, 0)} (ceiling {ceiling})'
        for path, ceiling in sorted(ceilings.items())
        if current.get(path, 0) < ceiling
    ]
    if tighten:
        print('Lower the ceiling in tools/check-allow-escape.py for files that shed @:allow(...):')
        for line in tighten:
            print('  ' + line)
        return 1
    print(f'Production @:allow(...) annotations: {sum(current.values())} in {len(current)} files (ceiling {sum(ceilings.values())})')
    return 0


if __name__ == '__main__':
    sys.exit(main())

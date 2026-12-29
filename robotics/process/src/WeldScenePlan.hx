package materia.process;

import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.SceneArtifactWelding.SceneArtifactWeldPass;
import materia.process.SceneArtifactWelding.SceneArtifactWeldSegment;
import materia.project.SceneArtifact.SceneArtifactTorchPose;
import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.skill.WeldPlan;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** One current scene pass interpreted identically by CAD planning and mission execution. */
class WeldScenePlan {
  public static function pass(weld:SceneArtifactWeld, pass:SceneArtifactWeldPass, frame:Transform3):WeldPlan {
    function pose(torch:SceneArtifactTorchPose):Transform3 return frame.compose(Transform3.from(Vec3(torch.position[0],
      torch.position[1], torch.position[2]),
      Quat(torch.rotation[0], torch.rotation[1], torch.rotation[2], torch.rotation[3])));
    final process = pass.process;
    // The open side of a corner is the bisector of its two faces' outward normals.
    function open(segment:SceneArtifactWeldSegment):Vec3 {
      final a = segment.normals[0];
      final b = segment.normals[1];
      return frame.rotation().rotate(Vec3(a[0] + b[0], a[1] + b[1], a[2] + b[2]).normalized());
    }
    final weave = pass.weave;
    final parameters:materia.process.skill.WeldPlan.WeldParameters = if (weave == null) {
      wireSpeed: process.wireSpeed,
      voltage: process.voltage,
      travelSpeed: process.travelSpeed,
      approach: process.approach,
      startDwell: process.startDwell,
      craterDwell: process.craterDwell,
      burnback: process.burnback
    } else {
      final pattern:materia.motion.path.WeavePattern = switch weave.pattern {
        case "sine":
          Sine;
        case "triangle":
          Triangle;
        case "zigzag":
          Zigzag;
        default:
          throw 'Unknown weave pattern "${weave.pattern}"';
      };
      {
        wireSpeed: process.wireSpeed,
        voltage: process.voltage,
        travelSpeed: process.travelSpeed,
        approach: process.approach,
        startDwell: process.startDwell,
        craterDwell: process.craterDwell,
        burnback: process.burnback,
        weave: materia.motion.path.WeaveProfile(pattern,
          weave.amplitude,
          weave.cyclesPerMetre,
          process.travelSpeed,
          weave.edgeDwell)
      };
    };
    final normals =
      [for (segment in weld.path) [for (normal in segment.normals) frame.transformVectorVec(Vec3(normal[0],
      normal[1],
      normal[2]))]];
    final base = [for (index in 0...weld.path.length) {
      final segment = weld.path[index];
      final start = pose(segment.start);
      final stop = pose(segment.stop);
      WeldSegment(start, stop, segment.seam, open(segment),
        normals[index][0].cross(normals[index][1]).norm() < 0.2 ? null : WeldJointGeometry(start.translation(),
        stop.translation(), normals[index][0], normals[index][1]));
    }];
    return WeldPlan(materia.process.WeldPassPath.offset(base, normals, pass.offset[0], pass.offset[1]), parameters);
  }
}

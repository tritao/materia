package processkit;

import materia.project.SceneArtifact.SceneArtifactTorchPose;
import materia.project.SceneArtifact.SceneArtifactWeld;
import materia.project.SceneArtifact.SceneArtifactWeldPass;
import materia.project.SceneArtifact.SceneArtifactWeldSegment;
import processkit.skill.WeldPlan.WeldSegment;
import processkit.skill.WeldPlan;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** One current scene pass interpreted identically by CAD planning and mission execution. */
class WeldScenePlan {
  public static function pass(weld:SceneArtifactWeld, pass:SceneArtifactWeldPass, frame:Transform3):WeldPlan {
    function pose(torch:SceneArtifactTorchPose):Transform3 return frame.compose(Transform3.from(new Vec3(torch.position[0],
      torch.position[1], torch.position[2]),
      new Quat(torch.rotation[0], torch.rotation[1], torch.rotation[2], torch.rotation[3])));
    var process = pass.process;
    // The open side of a corner is the bisector of its two faces' outward normals.
    function open(segment:materia.project.SceneArtifact.SceneArtifactWeldSegment):Vec3 {
      var a = segment.normals[0], b = segment.normals[1];
      return frame.rotation().rotate(new Vec3(a[0] + b[0], a[1] + b[1], a[2] + b[2]).normalized());
    }
    var weave = pass.weave;
    var parameters:processkit.skill.WeldPlan.WeldParameters = if (weave == null) {
      wireSpeed: process.wireSpeed,
      voltage: process.voltage,
      travelSpeed: process.travelSpeed,
      approach: process.approach,
      startDwell: process.startDwell,
      craterDwell: process.craterDwell,
      burnback: process.burnback
    } else {
      var pattern:motionkit.path.WeavePattern = switch weave.pattern {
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
        wireSpeed:process.wireSpeed,
          voltage:process.voltage,
          travelSpeed:process.travelSpeed,
          approach:process.approach,
          startDwell:process.startDwell,
          craterDwell:process.craterDwell,
          burnback:process.burnback,
          weave:new motionkit.path.WeaveProfile(pattern,
          weave.amplitude,
          weave.cyclesPerMetre,
          process.travelSpeed,
          weave.edgeDwell)
      };
    };
    var normals =
      [for (segment in weld.path)[for (normal in segment.normals) frame.transformVectorVec(new Vec3(normal[0],
      normal[1],
      normal[2]))]];
    var base = [for (index in 0...weld.path.length) {
      var segment = weld.path[index], start = pose(segment.start), stop = pose(segment.stop);
      new WeldSegment(start, stop, segment.seam, open(segment),
        normals[index][0].cross(normals[index][1]).norm() < 0.2 ? null : new WeldJointGeometry(start.translation(),
        stop.translation(), normals[index][0], normals[index][1]));
    }];
    return new WeldPlan(processkit.WeldPassPath.offset(base, normals, pass.offset[0], pass.offset[1]), parameters);
  }
}

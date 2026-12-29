import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.collision.CollisionMargins;
import materia.collision.native.NativeCollisionWorld;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.spatial.Transform3;

/** Inputs for auditing robot and tool clearance across the full prismatic door stroke. */
typedef TendingDoorSweepInput = {
  var fixtures:AssemblyState;
  var arm:AssemblyState;
  var placement:AssemblyFrame;
  var tool:SceneArtifactData;
  var ts:AssemblyState;
  var hulls:Map<String, Array<Array<Float>>>;
  var park:Array<Float>;
  var stroke:Float;
}

/** Robot/tool clearance through the entire prismatic door stroke, at park. Units: mm. */
class TendingDoorSweepAudit {
  static function pose(f:AssemblyFrame):Transform3 return Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);
  public static function run(input:TendingDoorSweepInput):TendingDoorSweep {
    final fixtures = input.fixtures;
    final arm = input.arm;
    final placement = input.placement;
    final tool = input.tool;
    final ts = input.ts;
    final hulls = input.hulls;
    final park = input.park;
    final stroke = input.stroke;
    final world = NativeCollisionWorld();
    final fixed = world.addBody(0);
    final moving = world.addBody(0);
    final names:Map<Int, String> = [];
    world.setBodyStatic(fixed, true);
    final parked = AssemblyState(arm.definition, arm.record());
    for (j in 0...6) parked.setJoint("j" + (j + 1), park[j]);
    for (o in parked.definition.occurrences) {
      final pieces = hulls.get("arm:" + o.definition);
      if (pieces == null) continue;
      for (piece in pieces) {
        final id = world.add(fixed, pose(AssemblyFrames.compose(placement, parked.worldPose(o.id))), Convex(piece));
        names.set(id, "arm/" + o.id);
      }
    }
    final wrist = AssemblyFrames.compose(placement, parked.worldPose("toolFlange"));
    final closed = AssemblyState(ts.definition, ts.record());
    final open = AssemblyState(ts.definition, ts.record());
    for (side in ["a", "b"]) {
      closed.setJoint(side + "-jaw-opening", 17);
      open.setJoint(side + "-jaw-opening", 25);
    }
    for (o in closed.definition.occurrences) {
      final part = [for (p in tool.parts) if (p.id == o.definition) p][0];
      final vertices = std.bytes.Bytes.alloc(part.vertexCount * 48);
      final from = AssemblyFrames.compose(wrist, closed.worldPose(o.id));
      final to = AssemblyFrames.compose(wrist,
        open.worldPose(o.id));
      for (end in 0...2) {
        for (i in 0...part.vertexCount) {
          final f = end == 0 ? from : to;
          final p = AssemblyFrames.transformPoint(f,
            part.vertices.getDouble(i * 24),
            part.vertices.getDouble(i * 24 + 8),
            part.vertices.getDouble(i * 24 + 16));
          final index = (end * part.vertexCount + i) * 24;
          vertices.setDouble(index, p.x);
          vertices.setDouble(index + 8, p.y);
          vertices.setDouble(index + 16, p.z);
        }
      }
      final id = world.add(fixed,
        Transform3.identity(),
        Convex(materia.spatial.ConvexHullVertices.enclosingFromMesh(vertices, part.vertexCount * 2, 0.001,
        0.151).vertices));
      names.set(id, "tool/" + o.id);
    }
    final shut = AssemblyState(fixtures.definition, fixtures.record());
    final openDoor = AssemblyState(fixtures.definition,
      fixtures.record());
    shut.setJoint("mill/door", 0);
    openDoor.setJoint("mill/door", stroke);
    var count = 0;
    for (o in shut.definition.occurrences) {
      final a = shut.worldPose(o.id);
      final b = openDoor.worldPose(o.id);
      final delta = AssemblyFrames.compose(AssemblyFrames.inverse(a),
        b);
      if (Math.abs(delta.x) + Math.abs(delta.y) + Math.abs(delta.z) < 1e-8) continue;
      if (Math.abs(delta.qx) + Math.abs(delta.qy) + Math.abs(delta.qz)
        > 1e-9) {
        throw "Door sweep needs prismatic motion";
      }
      final pieces = hulls.get("cell:" + o.definition);
      if (pieces == null || pieces.length == 0) throw "Moving door member has no collision geometry";
      for (piece in pieces) {
        final sweep = piece.copy();
        for (i in 0...(piece.length / 3).toInt()) {
          sweep.push(piece[i * 3] + delta.x);
          sweep.push(piece[i * 3 + 1] + delta.y);
          sweep.push(piece[i * 3 + 2] + delta.z);
        }
        final id = world.add(moving, pose(a), Convex(sweep));
        names.set(id, "door/" + o.id);
        count++;
      }
    }
    if (count == 0) throw "No moving door geometry found";
    final failure = world.violation(CollisionMargins.uniform(5));
    var message:Null<String> = null;
    if (failure != null) {
      message = names.get(failure.a)
        + " / " + names.get(failure.b) + " (" + failure.distance + " mm; requires " + failure.required + " mm)";
    }
    world.dispose();
    return {
      clear: failure == null,
      failure: message,
      sweptPieces: count,
      strokeMm: stroke,
      park: park,
      method: "Endpoint convex hulls enclose the complete prismatic door stroke; tool includes both full jaw strokes",
      scope: "Door versus parked robot, complete tool, both held blanks and static harness; machine guide contacts excluded"
    };
  }
}

import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.SheetEvaluation;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Select a conditioned table branch with the full mounted tool, carried stock and cell fixtures. */
class BendingHandlingReach {
  /** Every installed fixture participates, including curtains, cabinets and services. */
  public static function fixtures(cell:machinekit.assembly.MachineAssembly, rootFromPress:Transform3,
      ?separatelyChecked:Array<String>):collisionkit.CollisionDescription {
    var result = new collisionkit.CollisionDescription(), poses = cell.solvedPoses();
    for (member in cell.components()) {
      if (separatelyChecked != null && separatelyChecked.indexOf(member.id) >= 0) continue;
      if (member.id.startsWith("arm/") || member.id == "blank" || !member.component.hasGeometry()) continue;
      var frame = poses.get(member.id);
      if (frame == null) throw 'Cell fixture "${member.id}" has no solved pose';
      var pose = rootFromPress.compose(Transform3.from(new Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
        new Quat(frame.qx, frame.qy, frame.qz, frame.qw)));
      var authored = machinekit.component.CollisionHullFacet.of(member.component);
      var hulls:Array<Array<Float>> = [];
      if (authored != null) hulls = authored.hulls;
      else {
        var part = member.component.geometry();
        try {
          var mesh = part.shape.tessellate(0.1);
          hulls.push(cadkit.ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, 0.1,
            mesh.linearDeflection).vertices);
        } catch (failure:Exception) {
          part.close();
          throw failure;
        }
        part.close();
      }
      for (i in 0...hulls.length) result.addFixed(hulls.length == 1 ? member.id : member.id + '/piece-$i', pose,
        collisionkit.CollisionGeometry.Convex([for (value in hulls[i]) value * 0.001]), 1, 0.0,
        "complete authored fixture");
    }
    return result;
  }

  public static function solve(arm:Manipulator, reference:Array<Float>, target:Transform3, rootFromPress:Transform3,
      fixtures:collisionkit.CollisionDescription, sheet:Sheet, blankFromTool:Transform3, ?evaluation:SheetEvaluation,
      preferUnwound:Bool = false):Array<Float> {
    var pressFromBlank = rootFromPress.inverse().compose(target).compose(blankFromTool.inverse());
    var actual = evaluation == null ? sheet.evaluate(sheet.flat()) : evaluation;
    var stock = PressCollisionGeometry.placed(sheet, actual, millimetres(pressFromBlank));
    return solveFixed(arm, reference, target, rootFromPress, [], stock, fixtures, preferUnwound, null, true);
  }

  /** A fixture-held sheet stays fixed while the released tool approaches a different material face. */
  public static function solveFixed(arm:Manipulator, reference:Array<Float>, target:Transform3,
      rootFromPress:Transform3, press:Array<PressCollisionBody>, stock:Array<PressCollisionBody>,
      fixtures:Null<collisionkit.CollisionDescription>, preferUnwound:Bool = false, ?supportContact:String,
      stockCarried:Bool = false):Array<Float> {
    if (stockCarried && supportContact != null) throw "Carried stock needs its own checked material contact policy";
    var clearance:Null<BendingReachClearance> = stockCarried ? null
      : new BendingReachClearance(arm, reference, rootFromPress, press, stock, fixtures, supportContact);
    var starts = [reference.copy()], reasons:Array<String> = [];
    var lifts = BendingRobotGeometry.lifts(arm);
    var inverse = motionkit.robot.BranchIk.of(arm, new motionkit.kinematics.IkTolerance(0.00001, 0.0001, 250, 0.001));
    for (seed in BendingRobotGeometry.inverseSeeds(arm, inverse, target, reference)) starts.push(seed);
    var options = new IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
    var chosen:Null<Array<Float>> = null, distance = Math.POSITIVE_INFINITY;
    var minimumPosition = Math.POSITIVE_INFINITY, correspondingAngle = Math.POSITIVE_INFINITY, converged = 0;
    try {
      for (seed in starts) {
        var result = arm.solve(target, seed, options);
        if (result.positionError < minimumPosition) {
          minimumPosition = result.positionError;
          correspondingAngle = result.orientationError;
        }
        if (!result.converged) continue;
        converged++;
        // Released-tool flips can request an unwound branch; ordinary carried moves keep their reference turns.
        var q:Null<Array<Float>> = result.q;
        if (preferUnwound || BendingRobotGripCheck.marginFailure(arm, result.q) != null)
          q = BendingRobotGeometry.leastWound(arm, lifts, result.q);
        if (q == null) {
          if (reasons.indexOf("No bounded joint lift has the required margin") < 0)
            reasons.push("No bounded joint lift has the required margin");
          continue;
        }
        if (stockCarried) {
          if (clearance != null) {
            clearance.dispose();
            clearance = null;
          }
          // The stock was placed at this Cartesian target. Attach it at this
          // converged branch, so other IK windings cannot move its reference.
          clearance = BendingReachClearance.carrying(arm, q, rootFromPress, press, stock, fixtures);
        }
        if (clearance == null) throw "Handling reach lost its clearance world";
        var reason = clearance.violation(q);
        if (reason != null) {
          if (reasons.indexOf(reason) < 0) reasons.push(reason);
          continue;
        }
        var cost = 0.0;
        for (index in 0...reference.length) cost += (q[index] - reference[index]) * (q[index] - reference[index]);
        if (cost < distance) {
          chosen = q.copy();
          distance = cost;
        }
      }
    } catch (failure:Exception) {
      if (clearance != null) clearance.dispose();
      throw failure;
    }
    if (clearance != null) clearance.dispose();
    if (chosen == null) {
      if (converged == 0)
        throw new SheetDiagnosis("press.handling-reach",
          'No declared IK seed converges: smallest position residual $minimumPosition m, corresponding orientation residual $correspondingAngle rad');
      throw new SheetDiagnosis("press.handling-reach",
        "No converged IK branch clears the target: " + reasons.join("; "));
    }
    return chosen;
  }

  static function millimetres(pose:Transform3):Location {
    var rot = pose.rotation(), p = pose.translation();
    var x = rot.rotate(new Vec3(1, 0, 0)), z = rot.rotate(new Vec3(0, 0, 1));
    return new Location(new Plane(new Vector(p.x * 1000, p.y * 1000, p.z * 1000), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z)));
  }
}

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEvaluation;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Sheet and tool-to-blank frame carried during a handling reach query. */
typedef BendingCarriedStock = {
  sheet:Sheet,
  blankFromTool:Transform3,
  ?evaluation:SheetEvaluation
}

/** Press, stock and cell fixture geometry checked during a reach query. */
typedef BendingReachEnvironment = {
  rootFromPress:Transform3,
  press:Array<PressCollisionBody>,
  stock:Array<PressCollisionBody>,
  ?fixtures:materia.collision.CollisionDescription
}

/** Branch selection and contact policy for a handling reach query. */
typedef BendingReachOptions = {
  ?preferUnwound:Bool,
  ?supportContact:String,
  ?stockCarried:Bool
}

/** Select a conditioned table branch with the full mounted tool, carried stock and cell fixtures. */
class BendingHandlingReach {
  /** Every installed fixture participates, including curtains, cabinets and services. */
  public static function fixtures(cell:materia.machine.assembly.MachineAssembly, rootFromPress:Transform3,
      ?separatelyChecked:Array<String>):materia.collision.CollisionDescription {
    final result = materia.collision.CollisionDescription();
    final poses = cell.solvedPoses();
    for (member in cell.components()) {
      if (separatelyChecked != null && separatelyChecked.contains(member.id)) continue;
      if (member.id.startsWith("arm/") || member.id == "blank" || !member.component.hasGeometry()) continue;
      final frame = poses.get(member.id);
      if (frame == null) throw 'Cell fixture "${member.id}" has no solved pose';
      final pose = rootFromPress.compose(Transform3.from(Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
        Quat(frame.qx, frame.qy, frame.qz, frame.qw)));
      final authored = materia.machine.component.CollisionHullFacet.of(member.component);
      var hulls:Array<Array<Float>> = [];
      if (authored != null) {
        hulls = authored.hulls;
      }
      else {
        final part = member.component.geometry();
        defer part.close();
        final mesh = part.shape.tessellate(0.1);
        hulls.push(materia.spatial.ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, 0.1,
          mesh.linearDeflection).vertices);
      }
      for (i in 0...hulls.length) {
        result.addFixed(hulls.length == 1 ? member.id : member.id + '/piece-$i', pose,
          materia.collision.CollisionGeometry.Convex([for (value in hulls[i]) value * 0.001]), 1, 0.0,
          "complete authored fixture");
      }
    }
    return result;
  }

  public static function solve(arm:Manipulator, reference:ReadonlyArray<Float>, target:Transform3,
      rootFromPress:Transform3, fixtures:materia.collision.CollisionDescription, stock:BendingCarriedStock,
      preferUnwound:Bool = false):Array<Float> {
    final pressFromBlank = rootFromPress.inverse().compose(target).compose(stock.blankFromTool.inverse());
    final actual = stock.evaluation ?? stock.sheet.evaluate(stock.sheet.flat());
    final placedStock = PressCollisionGeometry.placed(stock.sheet, actual, millimetres(pressFromBlank));
    return solveFixed(arm, reference, target, {
      rootFromPress: rootFromPress,
      press: [],
      stock: placedStock,
      fixtures: fixtures
    }, {
      preferUnwound: preferUnwound,
      stockCarried: true
    });
  }

  /** A fixture-held sheet stays fixed while the released tool approaches a different material face. */
  public static function solveFixed(arm:Manipulator, reference:ReadonlyArray<Float>, target:Transform3,
      environment:BendingReachEnvironment, ?reachOptions:BendingReachOptions):Array<Float> {
    final preferUnwound = reachOptions?.preferUnwound ?? false;
    final supportContact = reachOptions?.supportContact;
    final stockCarried = reachOptions?.stockCarried ?? false;
    if (stockCarried && supportContact != null) throw "Carried stock needs its own checked material contact policy";
    final entry = reference.copy();
    var clearance:Null<BendingReachClearance> = stockCarried ? null
      : BendingReachClearance(arm, entry, environment.rootFromPress, environment.press, environment.stock, {
        fixtures: environment.fixtures,
        supportContact: supportContact
      });
    final starts = [entry];
    final reasons:Array<String> = [];
    final lifts = BendingRobotGeometry.lifts(arm);
    final inverse = materia.motion.robot.BranchIk.of(arm,
      materia.motion.kinematics.IkTolerance(0.00001, 0.0001, 250, 0.001));
    for (seed in BendingRobotGeometry.inverseSeeds(arm, inverse, target, entry)) starts.push(seed);
    final options = IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
    var chosen:Null<Array<Float>> = null;
    var distance = Math.POSITIVE_INFINITY;
    var minimumPosition = Math.POSITIVE_INFINITY;
    var correspondingAngle = Math.POSITIVE_INFINITY;
    var converged = 0;
    {
      defer {
        clearance?.dispose();
      }
      for (seed in starts) {
        final result = arm.solve(target, seed, options);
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
          if (!reasons.contains("No bounded joint lift has the required margin"))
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
          clearance = BendingReachClearance.carrying(arm, q, environment.rootFromPress, environment.press,
            environment.stock, environment.fixtures);
        }
        if (clearance == null) throw "Handling reach lost its clearance world";
        final reason = clearance.violation(q);
        if (reason != null) {
          if (!reasons.contains(reason)) reasons.push(reason);
          continue;
        }
        var cost = 0.0;
        for (index in 0...reference.length) cost += (q[index] - reference[index]) * (q[index] - reference[index]);
        if (cost < distance) {
          chosen = q.copy();
          distance = cost;
        }
      }
    }
    if (chosen == null) {
      if (converged == 0) {
        throw SheetDiagnosis("press.handling-reach",
          'No declared IK seed converges: smallest position residual $minimumPosition m, corresponding orientation residual $correspondingAngle rad');
      }
      throw SheetDiagnosis("press.handling-reach",
        "No converged IK branch clears the target: " + reasons.join("; "));
    }
    return chosen;
  }

  static function millimetres(pose:Transform3):Location {
    final rot = pose.rotation();
    final p = pose.translation();
    final x = rot.rotate(Vec3(1, 0, 0));
    final z = rot.rotate(Vec3(0, 0, 1));
    return Location(Plane(Vector(p.x * 1000, p.y * 1000, p.z * 1000), Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z)));
  }
}

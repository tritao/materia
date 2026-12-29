import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEvaluation;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Request to place a formed sheet onto a gravity-supported fixture surface. */
typedef BendingSupportPlacementRequest = {
  evaluation:SheetEvaluation,
  held:SheetGrip,
  next:SheetGrip,
  options:Array<SceneArtifactPlace>,
  name:String,
  arm:materia.robot.manipulation.Manipulator,
  reference:Array<Float>,
  fixtures:materia.collision.CollisionDescription,
  ?authorSeat:Bool
}

private typedef HandlingCheckRequest = {
  target:Transform3,
  hold:Bool,
  axis:Vec3,
  ?lift:Vec3,
  ?supportContact:String
}

/** Select a gravity-supported stock pose from real support surfaces. Units inside this search are mm. */
class BendingSupportPlacement {
  final supports:Map<String, SupportGeometry> = [];
  final shapes:Map<String, Array<SupportCandidate>> = [];

  public function new(final cell:BendingCell, final sheet:Sheet) {
    final poses = cell.solvedPoses();
    for (support in cell.regripSupports().concat(cell.outfeedSupports())) {
      final split = support.occurrence.splitOnceLast("/");
      final prefix = (split?.before ?? "") + "/";
      final boxes:Array<SupportBox> = [];
      var top:Null<SupportBox> = null;
      for (member in cell.components()) {
        if (member.id.startsWith(prefix) && member.component.hasGeometry()) {
          final part = member.component.geometry();
          final bounds = part.shape.bounds();
          final low = bounds.get_min();
          final high = bounds.get_max();
          final pose = poses.get(member.id);
          if (pose == null) {
            part.close();
            throw "Support has no solved physical placement";
          }
          if (Math.abs(pose.qx) + Math.abs(pose.qy) + Math.abs(pose.qz) > 1e-8) {
            part.close();
            throw "Stock support search requires level, axis-aligned support assemblies";
          }
          final box = {
            low: [low.get_x() + pose.x, low.get_y() + pose.y, low.get_z() + pose.z],
            high: [high.get_x() + pose.x, high.get_y() + pose.y, high.get_z() + pose.z]
          };
          part.close();
          boxes.push(box);
          if (member.id == support.occurrence) top = box;
        }
      }
      if (top == null) throw "Stock placement needs a physical support top";
      supports.set(support.occurrence, {top: top, boxes: boxes});
    }
  }

  /** Fixture access is checked over the actual generated curve, separately from stock grip clearance. */
  static function checkHandling(arm:materia.robot.manipulation.Manipulator, reference:Array<Float>,
      fixtures:materia.collision.CollisionDescription, timing:BendingCellTime, request:HandlingCheckRequest):Void {
    final clearance = BendingReachClearance(arm, reference, Transform3.identity(), [], [], {
      fixtures: fixtures,
      supportContact: request.supportContact
    });
    final velocity = materia.motion.robot.PlanningLimits.ofGroup(arm, null,
      BendingCellMotion.ARM_ACCELERATION).velocity;
    defer clearance.dispose();
    timing.handling(request.target, request.hold, request.axis, request.lift,
      plan -> clearance.checkMotion(plan, velocity));
  }

  public function rejection(evaluation:SheetEvaluation, held:SheetGrip, next:SheetGrip):Null<String> {
    return candidates(evaluation, held, next, cell.regripSupports()).length == 0
      ? "No support has a contact polygon carrying the stock centre of mass with both grips accessible" : null;
  }

  public function place(request:BendingSupportPlacementRequest):{
    seat:SceneArtifactPlace,
    heldTool:Transform3,
    above:Array<Float>,
    nextAbove:Array<Float>,
    nextAxis:Vec3,
    heldAxis:Vec3
  } {
    final evaluation = request.evaluation;
    final held = request.held;
    final next = request.next;
    final options = request.options;
    final name = request.name;
    final arm = request.arm;
    final reference = request.reference;
    final fixtures = request.fixtures;
    final authorSeat = request.authorSeat ?? true;
    final baseFromCell = cell.baseFromPress.compose(cell.cellFromPress.inverse());
    final heldLocal = transform(evaluation.wall(held.wall).compose(held.localFrame(sheet)))
      .compose(BendingVacuumTool.gripFromTcp());
    final nextLocal = transform(evaluation.wall(next.wall).compose(next.localFrame(sheet)))
      .compose(BendingVacuumTool.gripFromTcp());
    var reasons:Array<String> = [], attempted = 0;
    for (candidate in candidates(evaluation, held, next, options)) {
      attempted++;
      final root = Transform3.from(candidate.origin.scale(0.001), candidate.rotation);
      final target = baseFromCell.compose(root).compose(heldLocal);
      final vertical = baseFromCell.rotation().rotate(Vec3(0, 0, 1));
      final axis = baseFromCell.rotation().multiply(candidate.rotation)
        .multiply(transform(evaluation.wall(next.wall).compose(next.localFrame(sheet))).rotation())
        .rotate(Vec3(0, 0, 1));
      var above:Array<Float>, nextAbove:Array<Float> = [];
      try {
        final fixedStock = PressCollisionGeometry.placed(sheet, evaluation,
          location(cell.cellFromPress.inverse().compose(root)), BendingCell.SHEET_ERROR_MM);
        // Reject obstructed endpoint configurations before compiling either Cartesian path.
        BendingHandlingReach.solveFixed(arm, reference, target, {
          rootFromPress: cell.baseFromPress,
          press: [],
          stock: fixedStock,
          fixtures: fixtures
        }, {
          preferUnwound: true,
          supportContact: candidate.support.occurrence
        });
        if (name != "outfeed") {
          BendingHandlingReach.solveFixed(arm, reference, baseFromCell.compose(root).compose(nextLocal), {
            rootFromPress: cell.baseFromPress,
            press: [],
            stock: fixedStock,
            fixtures: fixtures
          }, {
            preferUnwound: true,
            supportContact: candidate.support.occurrence
          });
        }
        above = BendingHandlingReach.solve(arm, reference,
          Transform3.from(target.translation().add(vertical.scale(BendingMission.APPROACH_METRES)), target.rotation()),
          cell.baseFromPress, fixtures, {
            sheet: sheet,
            blankFromTool: heldLocal,
            evaluation: evaluation
          }, true);
        final handling = BendingCellTime(arm, above);
        checkHandling(arm, above, fixtures, handling, {
          target: target,
          hold: false,
          axis: vertical,
          supportContact: candidate.support.occurrence
        });
        // A regrip must also have a reachable Cartesian pickup, including the change in tool orientation.
        if (name != "outfeed") {
          final pickup = baseFromCell.compose(root).compose(nextLocal);
          final ready = cell.arm.ready();
          final clearance = BendingReachClearance(arm, ready, cell.baseFromPress, [], fixedStock, {
            fixtures: fixtures
          });
          var violation:Null<String>;
          {
            defer clearance.dispose();
            violation = clearance.violation(ready);
          }
          if (violation != null) throw "Regrip ready waypoint is obstructed: " + violation;
          nextAbove = BendingHandlingReach.solveFixed(arm, ready,
            Transform3.from(pickup.translation().add(axis.scale(BendingMission.APPROACH_METRES)), pickup.rotation()), {
              rootFromPress: cell.baseFromPress,
              press: [],
              stock: fixedStock,
              fixtures: fixtures
            }, {
              preferUnwound: true
            });
          handling.via([ready, nextAbove]);
          BendingHandlingReach.solve(arm, nextAbove,
            Transform3.from(pickup.translation().add(vertical.scale(BendingMission.APPROACH_METRES)),
            pickup.rotation()),
            cell.baseFromPress, fixtures, {
              sheet: sheet,
              blankFromTool: nextLocal,
              evaluation: evaluation
            });
          checkHandling(arm, nextAbove, fixtures, handling, {
            target: pickup,
            hold: true,
            axis: axis,
            lift: vertical,
            supportContact: candidate.support.occurrence
          });
        }
      } catch (failure:Exception) {
        final reason = '$failure';
        if (reasons.length < 3) reasons.push(reason);
        if (std.process.Environment.variable("PROCESS_PATH_PROFILE") == "1") {
          println('Support candidate $attempted ${candidate.support.occurrence} '
            + '${candidate.origin.x},${candidate.origin.y},${candidate.origin.z}: $reason');
        }
        continue;
      }
      final top = cell.solvedPoses().get(candidate.support.occurrence);
      if (top == null) throw "Support placement lost its solved support pose";
      final record:AssemblyFrame = AssemblyFrame(candidate.origin.x,
        candidate.origin.y, candidate.origin.z, candidate.rotation.x, candidate.rotation.y, candidate.rotation.z,
        candidate.rotation.w);
      if (authorSeat) {
        cell.addMemberConnector(candidate.support.occurrence, name,
          AssemblyFrames.compose(AssemblyFrames.inverse(top), record));
      }
      return {
        seat: {occurrence: candidate.support.occurrence, connector: name},
        heldTool: target,
        above: above,
        nextAbove: nextAbove,
        nextAxis: axis,
        heldAxis: vertical
      };
    }
    throw "No reachable gravity-supported stock placement: " + reasons.join("; ");
  }

  function candidates(evaluation:SheetEvaluation, held:SheetGrip, next:SheetGrip,
      options:Array<SceneArtifactPlace>):Array<SupportCandidate> {
    final key = [for (bend in sheet.bends()) evaluation.bend(bend.id).angle].join(",")
      + '/${held.wall}/${held.faceA}/${next.wall}/${next.faceA}/' + [for (s in options) s.occurrence].join(",");
    final cached = shapes.get(key);
    if (cached != null) return cached;
    final material = sheet.flat();
    for (bend in sheet.bends()) {
      material.set(bend.id, evaluation.bend(bend.id).angle);
    }
    final solid = materia.cad.modeling.Part(materia.cad.sheetmetal.SheetSolid.build(sheet, material));
    var centre:Vector;
    {
      defer solid.close();
      centre = solid.massProperties().centerOfMass;
    }
    final original = [for (body in PressCollisionGeometry.placed(sheet, evaluation, Location(Plane.XY()),
      BendingCell.SHEET_ERROR_MM)) for (piece in body.pieces()) piece];
    final result:Array<SupportCandidate> = [];
    for (wall in sheet.walls()) {
      for (face in [true, false]) {
        for (yaw in 0...4) {
          final frame = transform(evaluation.wall(wall.id).compose(SheetGrip(wall.id, Vec2(0, 0), face)
            .localFrame(sheet)));
          final rotation = Quat.fromAxisAngle(Vec3(0, 0, 1),
            yaw * Math.PI / 2).multiply(frame.rotation().conjugate());
          var allowed = true;
          var upward = false;
          for (grip in [held, next]) {
            final normal = rotation.multiply(transform(evaluation.wall(grip.wall).compose(grip.localFrame(sheet)))
              .rotation()).rotate(Vec3(0, 0, 1));
            if (normal.z < -1e-7) allowed = false;
            if (normal.z > 1e-7) upward = true;
          }
          // A change between opposed horizontal grips needs a fixture clamp.
          // A final release keeps the same grip and needs no new pickup access.
          final changesGrip = !BendTimeModel.sameGrip(held, next);
          if (!allowed || (changesGrip && !upward)) continue;
          final pieces = [for (piece in original) [for (v in piece.vertices()) {
            final p = rotation.rotate(Vec3(v.x, v.y, v.z));
            Vector(p.x, p.y, p.z);
          }]];
          final com = rotation.rotate(Vec3(centre.x, centre.y, centre.z));
          final wallPoints = [for (piece in original) if (piece.id.startsWith("wall:" + wall.id + ":"))
            for (v in piece.vertices()) rotation.rotate(Vec3(v.x, v.y, v.z))];
          var level = Math.POSITIVE_INFINITY;
          for (v in wallPoints) level = Math.min(level, v.z);
          for (support in options) {
            final geometry = supports.get(support.occurrence);
            if (geometry == null) throw "Support geometry was not compiled";
            final top:SupportBox = geometry.top;
            // Centring every part over the column misses accessible positions along a
            // support rail. Search the surface interior; every offset must still pass
            // the same material interference and centre-of-mass support checks.
            final offsets = [[0.0, 0.0]];
            for (fraction in [-0.25, 0.25, -0.4, 0.4]) {
              offsets.push([0.0, fraction]);
              offsets.push([fraction, 0.0]);
            }
            for (x in [-0.25, 0.25, -0.4, 0.4]) {
              for (y in [-0.25, 0.25, -0.4, 0.4]) offsets.push([x, y]);
            }
            for (offset in offsets) {
              final origin = Vec3((top.low[0] + top.high[0]) / 2 - com.x + offset[0] * (top.high[0] - top.low[0]),
                (top.low[1] + top.high[1]) / 2 - com.y + offset[1] * (top.high[1] - top.low[1]), top.high[2] - level);
              final contacts:Array<Vec2> = [];
              var collision = false;
              for (vertices in pieces) {
                final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
                final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
                for (v in vertices) {
                  final p = [v.x + origin.x, v.y + origin.y, v.z + origin.z];
                  for (i in 0...3) {
                    low[i] = Math.min(low[i], p[i]);
                    high[i] = Math.max(high[i], p[i]);
                  }
                }
                // Conservative material-box rejection includes the rail column, feet and table legs.
                for (box in geometry.boxes) {
                  if (low[0] < box.high[0] - BendingCell.SHEET_ERROR_MM
                    && high[0] > box.low[0] + BendingCell.SHEET_ERROR_MM
                    && low[1] < box.high[1] - BendingCell.SHEET_ERROR_MM
                    && high[1] > box.low[1] + BendingCell.SHEET_ERROR_MM
                    && low[2] < box.high[2] - BendingCell.SHEET_ERROR_MM
                    && high[2] > box.low[2] + BendingCell.SHEET_ERROR_MM) {
                    collision = true;
                  }
                }
                final facePoints = [for (v in vertices)
                  if (Math.abs(v.z - level) <= BendingCell.SHEET_ERROR_MM) Vec2(v.x + origin.x, v.y + origin.y)];
                if (low[2] >= top.high[2] - BendingCell.SHEET_ERROR_MM && facePoints.length >= 3) {
                  var polygon = hull(facePoints);
                  for (axis in 0...2) {
                    for (side in 0...2) {
                      polygon = clip(polygon, axis,
                        side == 0 ? top.low[axis] : top.high[axis], side == 0);
                    }
                  }
                  for (p in polygon) contacts.push(p);
                }
              }
              if (!collision && supported(contacts, Vec2(com.x + origin.x, com.y + origin.y)))
                result.push({support: support, origin: origin, rotation: rotation});
            }
          }
        }
      }
    }
    shapes.set(key, result);
    return result;
  }

  static function clip(points:Array<Vec2>, axis:Int, bound:Float, lower:Bool):Array<Vec2> {
    final result:Array<Vec2> = [];
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      final da = ((axis == 0 ? a.x : a.y) - bound) * (lower ? 1 : -1);
      final db = ((axis == 0 ? b.x : b.y) - bound) * (lower ? 1 : -1);
      if (da >= 0) result.push(a);
      if ((da >= 0) != (db >= 0))
        result.push(Vec2(a.x + (b.x - a.x) * da / (da - db), a.y + (b.y - a.y) * da / (da - db)));
    }
    return result;
  }

  /** Gravity is supported only inside the convex hull of the material's bottom contacts. */
  static function hull(points:Array<Vec2>):Array<Vec2> {
    points.sort((a, b) -> if (a.x < b.x) -1 else if (a.x > b.x) 1 else if (a.y < b.y) -1 else if (a.y > b.y) 1 else 0);
    final unique:Array<Vec2> = [];
    for (p in points) {
      if (unique.length == 0
        || Math.abs(p.x - unique[unique.length - 1].x) + Math.abs(p.y - unique[unique.length - 1].y) > 1e-7) {
        unique.push(p);
      }
    }
    if (unique.length < 3) return unique;
    function cross(a:Vec2, b:Vec2, c:Vec2):Float return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    final lower:Array<Vec2> = [];
    final upper:Array<Vec2> = [];
    for (p in unique) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 1e-9) lower.pop();
      lower.push(p);
    }
    for (i in 0...unique.length) {
      final p = unique[unique.length - 1 - i];
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 1e-9) upper.pop();
      upper.push(p);
    }
    lower.pop();
    upper.pop();
    return lower.concat(upper);
  }

  static function supported(points:Array<Vec2>, centre:Vec2):Bool {
    final hull = hull(points);
    function cross(a:Vec2, b:Vec2, c:Vec2):Float return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (hull.length < 3) return false;
    for (i in 0...hull.length) {
      if (cross(hull[i], hull[(i + 1) % hull.length], centre) <= 1e-6) return false;
    }
    return true;
  }

  static function location(pose:Transform3):Location {
    final rot = pose.rotation();
    final p = pose.translation();
    final x = rot.rotate(Vec3(1, 0, 0));
    final z = rot.rotate(Vec3(0, 0, 1));
    return Location(Plane(Vector(p.x * 1000, p.y * 1000, p.z * 1000), Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z)));
  }

  static function transform(location:Location):Transform3 {
    final plane = location.plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}

private typedef SupportBox = {low:Array<Float>, high:Array<Float>};
private typedef SupportGeometry = {top:SupportBox, boxes:Array<SupportBox>};
private typedef SupportCandidate = {support:SceneArtifactPlace, origin:Vec3, rotation:Quat};

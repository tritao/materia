import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetEvaluation;
import machinekit.pressbrake.planning.BendTimeModel;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactPlace;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;

/** Select a gravity-supported stock pose from real support surfaces. Units inside this search are mm. */
class BendingSupportPlacement {
  final cell:BendingCell;
  final sheet:Sheet;
  final supports:Map<String, SupportGeometry> = [];
  final shapes:Map<String, Array<SupportCandidate>> = [];

  public function new(cell:BendingCell, sheet:Sheet) {
    this.cell = cell;
    this.sheet = sheet;
    var poses = cell.solvedPoses();
    for (support in cell.regripSupports().concat(cell.outfeedSupports())) {
      var split = support.occurrence.splitOnceLast("/"), prefix = (split?.before ?? "") + "/";
      var boxes:Array<SupportBox> = [], top:Null<SupportBox> = null;
      for (member in cell.components()) {
        if (member.id.startsWith(prefix) && member.component.hasGeometry()) {
          var part = member.component.geometry(), bounds = part.shape.bounds();
          var low = bounds.get_min(), high = bounds.get_max(), pose = poses.get(member.id);
          if (pose == null) {
            part.close();
            throw "Support has no solved physical placement";
          }
          if (Math.abs(pose.qx) + Math.abs(pose.qy) + Math.abs(pose.qz) > 1e-8) {
            part.close();
            throw "Stock support search requires level, axis-aligned support assemblies";
          }
          var box = {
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
  static function checkHandling(arm:robotkit.manipulation.Manipulator, reference:Array<Float>,
      fixtures:collisionkit.CollisionDescription, timing:BendingCellTime, target:Transform3, hold:Bool, axis:Vec3,
      ?lift:Vec3, ?supportContact:String):Void {
    var clearance = new BendingReachClearance(arm, reference, Transform3.identity(), [], [], fixtures, supportContact);
    var velocity = motionkit.robot.PlanningLimits.ofGroup(arm, null, BendingCellMotion.ARM_ACCELERATION).velocity;
    defer clearance.dispose();
    timing.handling(target, hold, axis, lift, plan -> clearance.checkMotion(plan, velocity));
  }

  public function rejection(evaluation:SheetEvaluation, held:SheetGrip, next:SheetGrip):Null<String> {
    return candidates(evaluation, held, next, cell.regripSupports()).length == 0
      ? "No support has a contact polygon carrying the stock centre of mass with both grips accessible" : null;
  }

  public function place(evaluation:SheetEvaluation, held:SheetGrip, next:SheetGrip, options:Array<SceneArtifactPlace>,
      name:String, arm:robotkit.manipulation.Manipulator, reference:Array<Float>,
      fixtures:collisionkit.CollisionDescription, authorSeat:Bool = true):{
        seat:SceneArtifactPlace,
        heldTool:Transform3,
        above:Array<Float>,
        nextAbove:Array<Float>,
        nextAxis:Vec3,
        heldAxis:Vec3
      } {
    var baseFromCell = cell.baseFromPress.compose(cell.cellFromPress.inverse());
    var heldLocal = transform(evaluation.wall(held.wall).compose(held.localFrame(sheet)))
      .compose(BendingVacuumTool.gripFromTcp());
    var nextLocal = transform(evaluation.wall(next.wall).compose(next.localFrame(sheet)))
      .compose(BendingVacuumTool.gripFromTcp());
    var reasons:Array<String> = [], attempted = 0;
    for (candidate in candidates(evaluation, held, next, options)) {
      attempted++;
      var root = Transform3.from(candidate.origin.scale(0.001), candidate.rotation);
      var target = baseFromCell.compose(root).compose(heldLocal);
      var vertical = baseFromCell.rotation().rotate(new Vec3(0, 0, 1));
      var axis = baseFromCell.rotation().multiply(candidate.rotation)
        .multiply(transform(evaluation.wall(next.wall).compose(next.localFrame(sheet))).rotation())
        .rotate(new Vec3(0, 0, 1));
      var above:Array<Float>, nextAbove:Array<Float> = [];
      try {
        var fixedStock = PressCollisionGeometry.placed(sheet, evaluation,
          location(cell.cellFromPress.inverse().compose(root)), BendingCell.SHEET_ERROR_MM);
        // Reject obstructed endpoint configurations before compiling either Cartesian path.
        BendingHandlingReach.solveFixed(arm, reference, target, cell.baseFromPress, [], fixedStock, fixtures, true,
          candidate.support.occurrence);
        if (name != "outfeed") {
          BendingHandlingReach.solveFixed(arm, reference,
            baseFromCell.compose(root).compose(nextLocal), cell.baseFromPress, [], fixedStock, fixtures, true,
            candidate.support.occurrence);
        }
        above = BendingHandlingReach.solve(arm, reference,
          Transform3.from(target.translation().add(vertical.scale(BendingMission.APPROACH_METRES)), target.rotation()),
          cell.baseFromPress, fixtures, sheet, heldLocal, evaluation, true);
        var handling = new BendingCellTime(arm, above);
        checkHandling(arm, above, fixtures, handling, target, false, vertical, null, candidate.support.occurrence);
        // A regrip must also have a reachable Cartesian pickup, including the change in tool orientation.
        if (name != "outfeed") {
          var pickup = baseFromCell.compose(root).compose(nextLocal);
          var ready = cell.arm.ready();
          var clearance = new BendingReachClearance(arm, ready, cell.baseFromPress, [], fixedStock, fixtures);
          var violation:Null<String>;
          {
            defer clearance.dispose();
            violation = clearance.violation(ready);
          }
          if (violation != null) throw "Regrip ready waypoint is obstructed: " + violation;
          nextAbove = BendingHandlingReach.solveFixed(arm, ready,
            Transform3.from(pickup.translation().add(axis.scale(BendingMission.APPROACH_METRES)), pickup.rotation()),
            cell.baseFromPress, [], fixedStock, fixtures, true);
          handling.via([ready, nextAbove]);
          BendingHandlingReach.solve(arm, nextAbove,
            Transform3.from(pickup.translation().add(vertical.scale(BendingMission.APPROACH_METRES)),
            pickup.rotation()),
            cell.baseFromPress, fixtures, sheet, nextLocal, evaluation);
          checkHandling(arm, nextAbove, fixtures, handling, pickup, true, axis, vertical,
            candidate.support.occurrence);
        }
      } catch (failure:Exception) {
        var reason = '$failure';
        if (reasons.length < 3) reasons.push(reason);
        if (std.process.Environment.variable("PROCESS_PATH_PROFILE") == "1") {
          println('Support candidate $attempted ${candidate.support.occurrence} '
            + '${candidate.origin.x},${candidate.origin.y},${candidate.origin.z}: $reason');
        }
        continue;
      }
      var top = cell.solvedPoses().get(candidate.support.occurrence);
      if (top == null) throw "Support placement lost its solved support pose";
      var record:AssemblyFrame = new AssemblyFrame(candidate.origin.x,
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
    var key = [for (bend in sheet.bends()) evaluation.bend(bend.id).angle].join(",")
      + '/${held.wall}/${held.faceA}/${next.wall}/${next.faceA}/' + [for (s in options) s.occurrence].join(",");
    var cached = shapes.get(key);
    if (cached != null) return cached;
    var material = sheet.flat();
    for (bend in sheet.bends()) {
      material.set(bend.id, evaluation.bend(bend.id).angle);
    }
    var solid = new cadkit.modeling.Part(cadkit.sheetmetal.SheetSolid.build(sheet, material));
    var centre:Vector;
    {
      defer solid.close();
      centre = solid.massProperties().centerOfMass;
    }
    var original = [for (body in PressCollisionGeometry.placed(sheet, evaluation, new Location(Plane.XY()),
      BendingCell.SHEET_ERROR_MM)) for (piece in body.pieces()) piece];
    var result:Array<SupportCandidate> = [];
    for (wall in sheet.walls()) {
      for (face in [true, false]) {
        for (yaw in 0...4) {
          var frame = transform(evaluation.wall(wall.id).compose(new SheetGrip(wall.id, new Vec2(0, 0), face)
            .localFrame(sheet)));
          var rotation = Quat.fromAxisAngle(new Vec3(0, 0, 1),
            yaw * Math.PI / 2).multiply(frame.rotation().conjugate());
          var allowed = true, upward = false;
          for (grip in [held, next]) {
            var normal = rotation.multiply(transform(evaluation.wall(grip.wall).compose(grip.localFrame(sheet)))
              .rotation()).rotate(new Vec3(0, 0, 1));
            if (normal.z < -1e-7) allowed = false;
            if (normal.z > 1e-7) upward = true;
          }
          // A change between opposed horizontal grips needs a fixture clamp.
          // A final release keeps the same grip and needs no new pickup access.
          var changesGrip = !BendTimeModel.sameGrip(held, next);
          if (!allowed || (changesGrip && !upward)) continue;
          var pieces = [for (piece in original) [for (v in piece.vertices()) {
            var p = rotation.rotate(new Vec3(v.x, v.y, v.z));
            new Vector(p.x, p.y, p.z);
          }]];
          var com = rotation.rotate(new Vec3(centre.x, centre.y, centre.z));
          var wallPoints = [for (piece in original) if (piece.id.startsWith("wall:" + wall.id + ":"))
            for (v in piece.vertices()) rotation.rotate(new Vec3(v.x, v.y, v.z))];
          var level = Math.POSITIVE_INFINITY;
          for (v in wallPoints) level = Math.min(level, v.z);
          for (support in options) {
            var geometry = supports.get(support.occurrence);
            if (geometry == null) throw "Support geometry was not compiled";
            var top:SupportBox = geometry.top;
            // Centring every part over the column misses accessible positions along a
            // support rail. Search the surface interior; every offset must still pass
            // the same material interference and centre-of-mass support checks.
            var offsets = [[0.0, 0.0]];
            for (fraction in [-0.25, 0.25, -0.4, 0.4]) {
              offsets.push([0.0, fraction]);
              offsets.push([fraction, 0.0]);
            }
            for (x in [-0.25, 0.25, -0.4, 0.4]) {
              for (y in [-0.25, 0.25, -0.4, 0.4]) offsets.push([x, y]);
            }
            for (offset in offsets) {
              var origin = new Vec3((top.low[0] + top.high[0]) / 2 - com.x + offset[0] * (top.high[0] - top.low[0]),
                (top.low[1] + top.high[1]) / 2 - com.y + offset[1] * (top.high[1] - top.low[1]), top.high[2] - level);
              var contacts:Array<Vec2> = [], collision = false;
              for (vertices in pieces) {
                var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
                var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
                for (v in vertices) {
                  var p = [v.x + origin.x, v.y + origin.y, v.z + origin.z];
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
                var facePoints = [for (v in vertices)
                  if (Math.abs(v.z - level) <= BendingCell.SHEET_ERROR_MM) new Vec2(v.x + origin.x, v.y + origin.y)];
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
              if (!collision && supported(contacts, new Vec2(com.x + origin.x, com.y + origin.y)))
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
    var result:Array<Vec2> = [];
    for (i in 0...points.length) {
      var a = points[i], b = points[(i + 1) % points.length];
      var da = ((axis == 0 ? a.x : a.y) - bound) * (lower ? 1 : -1);
      var db = ((axis == 0 ? b.x : b.y) - bound) * (lower ? 1 : -1);
      if (da >= 0) result.push(a);
      if ((da >= 0) != (db >= 0))
        result.push(new Vec2(a.x + (b.x - a.x) * da / (da - db), a.y + (b.y - a.y) * da / (da - db)));
    }
    return result;
  }

  /** Gravity is supported only inside the convex hull of the material's bottom contacts. */
  static function hull(points:Array<Vec2>):Array<Vec2> {
    points.sort((a, b) -> a.x < b.x ? -1 : a.x > b.x ? 1 : a.y < b.y ? -1 : a.y > b.y ? 1 : 0);
    var unique:Array<Vec2> = [];
    for (p in points) {
      if (unique.length == 0
        || Math.abs(p.x - unique[unique.length - 1].x) + Math.abs(p.y - unique[unique.length - 1].y) > 1e-7) {
        unique.push(p);
      }
    }
    if (unique.length < 3) return unique;
    function cross(a:Vec2, b:Vec2, c:Vec2):Float return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    var lower:Array<Vec2> = [], upper:Array<Vec2> = [];
    for (p in unique) {
      while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 1e-9) lower.pop();
      lower.push(p);
    }
    for (i in 0...unique.length) {
      var p = unique[unique.length - 1 - i];
      while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 1e-9) upper.pop();
      upper.push(p);
    }
    lower.pop();
    upper.pop();
    return lower.concat(upper);
  }

  static function supported(points:Array<Vec2>, centre:Vec2):Bool {
    var hull = hull(points);
    function cross(a:Vec2, b:Vec2, c:Vec2):Float return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (hull.length < 3) return false;
    for (i in 0...hull.length) {
      if (cross(hull[i], hull[(i + 1) % hull.length], centre) <= 1e-6) return false;
    }
    return true;
  }

  static function location(pose:Transform3):Location {
    var rot = pose.rotation(), p = pose.translation();
    var x = rot.rotate(new Vec3(1, 0, 0)), z = rot.rotate(new Vec3(0, 0, 1));
    return new Location(new Plane(new Vector(p.x * 1000, p.y * 1000, p.z * 1000), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z)));
  }

  static function transform(location:Location):Transform3 {
    var plane = location.plane, p = plane.origin, x = plane.xDirection, y = plane.yDirection, z = plane.normal;
    return Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}

private typedef SupportBox = {low:Array<Float>, high:Array<Float>};
private typedef SupportGeometry = {top:SupportBox, boxes:Array<SupportBox>};
private typedef SupportCandidate = {support:SceneArtifactPlace, origin:Vec3, rotation:Quat};

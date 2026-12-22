import cadkit.ConvexHullVertices;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.native.NativeCollisionWorld;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripCandidateResult;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.process.pressbrake.PressBendFollowTarget;
import machinekit.robotics.EndEffector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import robotkit.collision.CollisionClearance;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Mounted tool hulls filter supported grips before bend-order search; the robot filter extends this check. */
class BendingToolGripCheck implements GripCheck {
  static inline var MESH_ERROR_MM:Float = 0.1;
  final patch:GeometricGripCheck;
  final press:PressGeometry;
  final hulls:Array<Array<Float>> = [];
  final names:Array<String> = [];
  final cupHulls:Array<Bool> = [];

  public function new(press:PressGeometry, patch:GeometricGripCheck, ?mounted:EndEffector) {
    this.press = press;
    this.patch = patch;
    var tool = mounted == null ? new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50)) : mounted;
    if (tool.primaryFrame == null) throw "Tool grip checking needs an explicit primary contact frame";
    var contactMembers = BendingStockClearance.contacts(tool);
    var solved = tool.solve();
    var contact = AssemblyFrames.compose(solved.mountWorld, tool.mountTFrame(tool.primaryFrame).raw());
    for (member in tool.components()) if (member.component.hasGeometry()) {
      var frame = solved.poses.get(member.id);
      if (frame == null) throw 'Tool grip check lost ${member.id}';
      var tcpFromMember = transform(AssemblyFrames.compose(AssemblyFrames.inverse(contact), frame));
      var part = member.component.geometry();
      try {
        var mesh = part.shape.tessellate(MESH_ERROR_MM);
        var enclosing = ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, MESH_ERROR_MM, 0);
        var points = enclosing.vertices, hull:Array<Float> = [];
        for (i in 0...(points.length / 3).toInt()) {
          var p = tcpFromMember.transformPointVec(new Vec3(points[i * 3] * 0.001, points[i * 3 + 1] * 0.001,
            points[i * 3 + 2] * 0.001));
          hull.push(p.x);
          hull.push(p.y);
          hull.push(p.z);
        }
        hulls.push(hull);
        names.push(member.id);
        cupHulls.push(contactMembers.indexOf(member.id) >= 0);
      } catch (error:Exception) {
        part.close();
        throw error;
      }
      part.close();
    }
  }

  public function checkCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
      gauge:BackgaugeStroke):Array<GripCandidateResult> {
    return checkSamples(sheet, setup, grips, gauge, false);
  }

  public function checkClampCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
      gauge:BackgaugeStroke):Array<GripCandidateResult>
    return checkSamples(sheet, setup, grips, gauge, true);

  function checkSamples(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>, gauge:BackgaugeStroke,
      clampOnly:Bool):Array<GripCandidateResult> {
    var result = clampOnly ? patch.checkClampCandidates(sheet, setup, grips, gauge)
      : patch.checkCandidates(sheet, setup, grips, gauge);
    var station = press.station(setup.station), stroke = setup.stroke();
    var gripFromTcp = BendingVacuumTool.gripFromTcp();
    var margins = new CollisionMargins(3, CollisionClearance.MARGIN);
    for (sample in 0...(clampOnly ? 1 : stroke.length)) {
      var remaining = false;
      for (candidate in result) switch candidate {
        case GripAccepted(_): remaining = true;
        case GripRejected(_, _):
      }
      if (!remaining) break;
      var pose = stroke[sample], travel = station.ramTravel(pose.depth);
      var world = new NativeCollisionWorld(), labels:Map<Int, String> = new Map();
      try {
        var carrier = world.addBody(0), cupObjects:Array<Int> = [];
        for (i in 0...hulls.length) {
          var object = world.add(carrier, Transform3.identity(), CollisionGeometry.Convex(hulls[i]));
          world.setInflation(object, MESH_ERROR_MM * 0.001);
          labels.set(object, names[i]);
          if (cupHulls[i]) cupObjects.push(object);
        }
        addFixtures(world, labels, PressCollisionGeometry.tools(press, travel), 1);
        for (x in clampOnly ? [gauge.registeredX] : sample == 0 ? gauge.withdrawal() : [gauge.strokeX])
          addFixtures(world, labels,
            PressCollisionGeometry.machineMembers(press, travel, x, gauge.r,
            station.ramTravel(stroke[stroke.length - 1].depth)),
            1);
        var stockObjects = addFixtures(world, labels, PressCollisionGeometry.sheet(sheet, pose), 2);
        BendingStockClearance.apply(world, stockObjects, cupObjects);
        for (i in 0...grips.length) switch result[i] {
          case GripRejected(_, _):
          case GripAccepted(grip):
            var target = PressBendFollowTarget.atPose(sheet, pose, grip, Transform3.identity(), gripFromTcp);
            world.setBodyPose(carrier, target);
            var hit = world.violation(margins);
            if (hit != null) {
              var a = labels.get(hit.a), b = labels.get(hit.b);
              if (a == null || b == null) throw "Tool grip check lost collision object ownership";
              result[i] = GripRejected(grip,
                new SheetDiagnosis("press.tool-grip-clearance",
                '$a/$b at sample $sample: ${hit.distance} m, required ${hit.required} m', [
                  "wall:" + grip.wall,
                  a + "/" + b,
                  'grip:${grip.center.x}/${grip.center.y}/faceA:${grip.faceA}/rotation:${grip.rotation}'
                ]));
            }
        }
      } catch (error:Exception) {
        world.dispose();
        throw error;
      }
      world.dispose();
    }
    return result;
  }

  static function addFixtures(world:NativeCollisionWorld, labels:Map<Int, String>, bodies:Array<PressCollisionBody>,
      group:Int):Array<Int> {
    var objects:Array<Int> = [];
    for (body in bodies) {
      var fixed = world.addBody(group);
      world.setBodyStatic(fixed, true);
      for (piece in body.pieces()) {
        var points:Array<Float> = [];
        for (p in piece.vertices()) {
          points.push(p.x * 0.001);
          points.push(p.y * 0.001);
          points.push(p.z * 0.001);
        }
        var object = world.add(fixed, Transform3.identity(), CollisionGeometry.Convex(points));
        world.setInflation(object, body.error * 0.001);
        labels.set(object, '${body.owner}/' + piece.id);
        objects.push(object);
      }
    }
    return objects;
  }

  static function transform(frame:AssemblyFrame):Transform3
    return Transform3.from(new Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
      new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}

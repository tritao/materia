import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.sheetmetal.Sheet;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.pressbrake.planning.BackgaugeStroke;
import materia.machine.pressbrake.planning.BendSetupResult;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripCandidateResult;
import materia.machine.pressbrake.planning.GripCheck;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.process.pressbrake.PressBendFollowTarget;
import materia.machine.robotics.EndEffector;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.robot.collision.CollisionClearance;
import materia.spatial.ConvexHullVertices;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Mounted tool hulls filter supported grips before bend-order search; the robot filter extends this check. */
class BendingToolGripCheck implements GripCheck {
  static inline final MESH_ERROR_MM:Float = 0.1;
  final hulls:Array<Array<Float>> = [];
  final names:Array<String> = [];
  final cupHulls:Array<Bool> = [];

  public function new(final press:PressGeometry, final patch:GeometricGripCheck, ?mounted:EndEffector) {
    final tool = mounted ?? BendingVacuumTool().build(materia.machine.robotics.RobotFlange(50));
    final primaryFrame = tool.primaryFrame;
    if (primaryFrame == null) throw "Tool grip checking needs an explicit primary contact frame";
    final contactMembers = BendingStockClearance.contacts(tool);
    final solved = tool.solve();
    final contact = AssemblyFrames.compose(solved.mountWorld, tool.mountTFrame(primaryFrame).raw());
    for (member in tool.components()) {
      if (member.component.hasGeometry()) {
        final frame = solved.poses.get(member.id);
        if (frame == null) throw 'Tool grip check lost ${member.id}';
        final tcpFromMember = transform(AssemblyFrames.compose(AssemblyFrames.inverse(contact), frame));
        final part = member.component.geometry();
        defer part.close();
        final mesh = part.shape.tessellate(MESH_ERROR_MM);
        final enclosing = ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, MESH_ERROR_MM, 0);
        final points = enclosing.vertices;
        final hull:Array<Float> = [];
        for (i in 0...(points.length / 3).toInt()) {
          final p = tcpFromMember.transformPointVec(Vec3(points[i * 3] * 0.001, points[i * 3 + 1] * 0.001,
            points[i * 3 + 2] * 0.001));
          hull.push(p.x);
          hull.push(p.y);
          hull.push(p.z);
        }
        hulls.push(hull);
        names.push(member.id);
        cupHulls.push(contactMembers.contains(member.id));
      }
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
    final result = clampOnly ? patch.checkClampCandidates(sheet, setup, grips, gauge)
      : patch.checkCandidates(sheet, setup, grips, gauge);
    final station = press.station(setup.station);
    final stroke = setup.stroke();
    final gripFromTcp = BendingVacuumTool.gripFromTcp();
    final margins = CollisionMargins(3, CollisionClearance.MARGIN);
    for (sample in 0...(clampOnly ? 1 : stroke.length)) {
      var remaining = false;
      for (candidate in result) {
        if (candidate is GripAccepted(_)) {
          remaining = true;
        }
      }
      if (!remaining) break;
      final pose = stroke[sample];
      final travel = station.ramTravel(pose.depth);
      final world = NativeCollisionWorld();
      final labels:Map<Int, String> = Map();
      defer world.dispose();
      final carrier = world.addBody(0);
      final cupObjects:Array<Int> = [];
      for (i in 0...hulls.length) {
        final object = world.add(carrier, Transform3.identity(), CollisionGeometry.Convex(hulls[i]));
        world.setInflation(object, MESH_ERROR_MM * 0.001);
        labels.set(object, names[i]);
        if (cupHulls[i]) cupObjects.push(object);
      }
      addFixtures(world, labels, PressCollisionGeometry.tools(press, travel), 1);
      for (x in if (clampOnly) [gauge.registeredX] else if (sample == 0) gauge.withdrawal() else [gauge.strokeX]) {
        addFixtures(world, labels,
          PressCollisionGeometry.machineMembers(press, travel, x, gauge.r,
          station.ramTravel(stroke[stroke.length - 1].depth)),
          1);
      }
      final stockObjects = addFixtures(world, labels, PressCollisionGeometry.sheet(sheet, pose), 2);
      BendingStockClearance.apply(world, stockObjects, cupObjects);
      for (i in 0...grips.length) {
        if (result[i] is GripAccepted(grip)) {
          final target = PressBendFollowTarget.atPose(sheet, pose, grip, Transform3.identity(), gripFromTcp);
          world.setBodyPose(carrier, target);
          final hit = world.violation(margins);
          if (hit != null) {
            final a = labels.get(hit.a);
            final b = labels.get(hit.b);
            if (a == null || b == null) throw "Tool grip check lost collision object ownership";
            result[i] = GripRejected(grip,
              SheetDiagnosis("press.tool-grip-clearance",
              '$a/$b at sample $sample: ${hit.distance} m, required ${hit.required} m', [
                "wall:" + grip.wall,
                a + "/" + b,
                'grip:${grip.center.x}/${grip.center.y}/faceA:${grip.faceA}/rotation:${grip.rotation}'
              ]));
          }
        }
      }
    }
    return result;
  }

  static function addFixtures(world:NativeCollisionWorld, labels:Map<Int, String>, bodies:Array<PressCollisionBody>,
      group:Int):Array<Int> {
    final objects:Array<Int> = [];
    for (body in bodies) {
      final fixed = world.addBody(group);
      world.setBodyStatic(fixed, true);
      for (piece in body.pieces()) {
        final points:Array<Float> = [];
        for (p in piece.vertices()) {
          points.push(p.x * 0.001);
          points.push(p.y * 0.001);
          points.push(p.z * 0.001);
        }
        final object = world.add(fixed, Transform3.identity(), CollisionGeometry.Convex(points));
        world.setInflation(object, body.error * 0.001);
        labels.set(object, '${body.owner}/' + piece.id);
        objects.push(object);
      }
    }
    return objects;
  }

  static function transform(frame:AssemblyFrame):Transform3
    return Transform3.from(Vec3(frame.x * 0.001, frame.y * 0.001, frame.z * 0.001),
      Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}

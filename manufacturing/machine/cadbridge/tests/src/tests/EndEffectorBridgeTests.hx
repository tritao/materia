package tests;

import CadKit;
import materia.cadbridge.EndEffectorBridge;
import materia.cadbridge.EndEffectorCollision;
import materia.cadbridge.EndEffectorCollision.EndEffectorCollisionOptions;
import materia.cadbridge.MachineAssemblyMassBridge;
import materia.cadbridge.SuctionCapacityBridge;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import eoat.EndEffectorExample;
import eoat.SchmalzEndEffectorExample;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.PneumaticComponents;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.robotics.RoboticsComponents;
import materia.robot.material.LoadLimits;
import materia.robot.model.Link;
import materia.robot.spatial.Inertia3;
import materia.robot.tool.MassProperties;
import materia.robot.tool.SuctionCapacityChecker;
import materia.robot.tool.SuctionMotionSample;
import materia.robot.tool.ToolGeometry;
import materia.robot.tool.WorkpieceLoad;
import materia.spatial.ConvexHullVertices;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;
import tests.CadBridgeFixtures.BridgeCollisionBlock;
import tests.CadBridgeFixtures.BridgeEndEffectorPart;
import tests.CadBridgeFixtures.BridgeMassPart;
import tests.CadBridgeFixtures.BridgePayloadPart;
import tests.CadBridgeTestSupport.approx;
import tests.CadBridgeTestSupport.buildUR5Fixture;
import tests.CadBridgeTestSupport.check;

/** End effector collision hulls, mass, suction capacity and tool geometry through the CadKit bridge. */
class EndEffectorBridgeTests {
  public static function run():Void {
    // Decoding a saved end effector set looks its recipes up in the default registry.
    RoboticsComponents.registerDefault();
    PneumaticComponents.registerDefault();
    testEnclosingHull();
    testEndEffectorCollisionPieces();
    testMachineAssemblyMassBridge();
    testEndEffectorBridge();
    testSuctionCapacityBridge();
    testSchmalzEndEffector();
  }

  static function testEnclosingHull():Void {
    final count = 32;
    final mesh = Bytes.alloc(count * 24);
    for (index in 0...count) {
      final angle = index * Math.PI * 2 / count;
      mesh.setDouble(index * 24, Math.cos(angle) * 10);
      mesh.setDouble(index * 24 + 8, Math.sin(angle) * 10);
      mesh.setDouble(index * 24 + 16, index % 2 == 0 ? 2 : -2);
    }
    final hull = ConvexHullVertices.enclosingFromMesh(mesh, count, 0.1);
    check(hull.vertices.length >= 12 && hull.vertices.length <= 192, "enclosing hull respects the convex vertex limit");
    for (xi in 0...3) {
      for (yi in 0...3) {
        for (zi in 0...3) {
          final x = xi - 1;
          final y = yi - 1;
          final z = zi - 1;
          if (x == 0 && y == 0 && z == 0) continue;
          var meshSupport = Math.NEGATIVE_INFINITY;
          var hullSupport = Math.NEGATIVE_INFINITY;
          for (index in 0...count) {
            final at = index * 24;
            meshSupport = Math.max(meshSupport,
              x * mesh.getDouble(at) + y * mesh.getDouble(at + 8) + z * mesh.getDouble(at + 16));
          }
          for (index in 0...(hull.vertices.length / 3).toInt()) {
            final at = index * 3;
            hullSupport = Math.max(hullSupport,
              x * hull.vertices[at] + y * hull.vertices[at + 1] + z * hull.vertices[at + 2]);
          }
          check(hullSupport + 1e-6 >= meshSupport, "k-DOP encloses every sampled mesh support");
        }
      }
    }
    final cylinder = Shape.cylinder(30, 60);
    final cylinderMesh = cylinder.tessellateRelative(0.1);
    final cylinderHull = ConvexHullVertices.enclosingFromMesh(cylinderMesh.vertices,
      cylinderMesh.vertexCount,
      0.1,
      cylinderMesh.linearDeflection + 0.05);
    final cylinderBounds = cylinder.bounds();
    final minZ = cylinderBounds.get_min().get_z();
    final maxZ = cylinderBounds.get_max().get_z();
    final centerX = (cylinderBounds.get_min().get_x() + cylinderBounds.get_max().get_x()) * 0.5;
    final centerY = (cylinderBounds.get_min().get_y() + cylinderBounds.get_max().get_y()) * 0.5;
    var rimEnclosed = true;
    for (sample in 0...128) {
      final angle = sample * Math.PI * 2 / 128;
      final point = [centerX + 30 * Math.cos(angle), centerY + 30 * Math.sin(angle), sample % 2 == 0 ? minZ : maxZ];
      for (xi in 0...3) {
        for (yi in 0...3) {
          for (zi in 0...3) {
            final x = xi - 1;
            final y = yi - 1;
            final z = zi - 1;
            if (x == 0 && y == 0 && z == 0) continue;
            final length = Math.sqrt(x * x + y * y + z * z);
            var support = Math.NEGATIVE_INFINITY;
            for (vertex in 0...(cylinderHull.vertices.length / 3).toInt()) {
              final at = vertex * 3;
              support = Math.max(support,
                (x * cylinderHull.vertices[at]
                + y * cylinderHull.vertices[at + 1] + z * cylinderHull.vertices[at + 2]) / length);
            }
            if ((x * point[0] + y * point[1] + z * point[2]) / length > support + 1e-6) rimEnclosed = false;
          }
        }
      }
    }
    cylinder.close();
    check(rimEnclosed, "coarse cylinder exact rim is enclosed");
  }

  static function testEndEffectorCollisionPieces():Void {
    final effector = EndEffector();
    effector.addComponent("bar", BridgeCollisionBlock(100, 10, 10, 90));
    effector.addComponent("upright", BridgeCollisionBlock(10, 10, 100, 0));
    effector.mount("bar", "mount");
    effector.addMate("corner", "fixed", "bar", "end", "upright", "mount");
    effector.workingFrame("tip", "upright", "end", true);
    final solved = effector.solve();
    final pose = effector.mountTFrame("tip");
    final reused = effector.mountTFrame("tip", null, solved);
    check(approx(pose.raw().x, reused.raw().x, 1e-9) && approx(pose.raw().y, reused.raw().y, 1e-9)
      && approx(pose.raw().z,
      reused.raw().z,
      1e-9),
      "shared solve preserves TCP pose");
    check(approx(effector.massPropertiesAtMount().mass, effector.massPropertiesAtMount(null, solved).mass, 1e-9),
      "shared solve preserves mount mass");
    final collision = EndEffectorCollision.pieces(effector, null, null, solved);
    check(collision.pieces.length == 2 && collision.excluded.length == 0,
      "L-shaped effector keeps separate conservative pieces");
    final tool = EndEffectorBridge.toTool(effector, "tip");
    final bounds = ToolGeometry.bounds(tool.collision);
    final point = [0.05, -0.05, 0.005];
    final insideBox = Math.abs(point[0] - bounds.centre.x) < bounds.halfExtents.x
      && Math.abs(point[1] - bounds.centre.y)
      < bounds.halfExtents.y && Math.abs(point[2] - bounds.centre.z) < bounds.halfExtents.z;
    var insidePieceBounds = false;
    for (piece in collision.pieces) {
      final pieceBounds = ToolGeometry.bounds(ToolGeometry.convex([piece.vertices], 0));
      if (Math.abs(point[0] - pieceBounds.centre.x) < pieceBounds.halfExtents.x
        && Math.abs(point[1] - pieceBounds.centre.y) < pieceBounds.halfExtents.y
        && Math.abs(point[2] - pieceBounds.centre.z) < pieceBounds.halfExtents.z) {
        insidePieceBounds = true;
      }
    }
    check(insideBox && !insidePieceBounds, "empty L corner is clear of every piece");
    effector.addComponent("screw", BridgeCollisionBlock(2, 2, 2, 0));
    effector.addMate("screw-mount", "fixed", "bar", "end", "screw", "mount");
    final merged = EndEffectorCollision.pieces(effector);
    check(merged.pieces.length == 2 && merged.merged.contains("screw"),
      "small member merges into a neighbouring piece");
    final twoPieceBudget = EndEffectorCollision.pieces(effector, null, EndEffectorCollisionOptions(0, 2));
    check(twoPieceBudget.pieces.length == 2 && twoPieceBudget.merged.contains("screw"),
      "two-piece budget merges the smallest member");
    final limited = EndEffectorCollision.pieces(effector, null, EndEffectorCollisionOptions(0, 1));
    check(limited.pieces.length == 1 && limited.merged.length == 2, "piece limit merges without dropping members");
    effector.excludeFromCollision("screw");
    final excluded = EndEffectorCollision.pieces(effector);
    check(excluded.excluded.contains("screw") && excluded.pieces.length == 2,
      "only explicit exclusion drops a member");

    final remote = EndEffector();
    remote.addComponent("bar", BridgeCollisionBlock(100, 10, 10, 90));
    remote.addComponent("sensor", BridgeCollisionBlock(2, 2, 2, 0));
    remote.mount("bar", "mount");
    remote.addMate("sensor-mount", "fixed", "bar", "sensor", "sensor", "mount");
    final separate = EndEffectorCollision.pieces(remote);
    check(separate.pieces.length == 2 && separate.merged.length == 0,
      "distant small sensor remains a separate collision piece");
    final gapPoint = Vec3(0.2, 0, 0);
    var gapCovered = false;
    for (piece in separate.pieces) {
      final box = ToolGeometry.bounds(ToolGeometry.convex([piece.vertices], 0));
      if (Math.abs(gapPoint.x - box.centre.x) <= box.halfExtents.x && Math.abs(gapPoint.y - box.centre.y)
        <= box.halfExtents.y && Math.abs(gapPoint.z - box.centre.z) <= box.halfExtents.z) {
        gapCovered = true;
      }
    }
    check(!gapCovered, "gap between bar and sensor remains free");
    final budgeted = EndEffectorCollision.pieces(remote, null, EndEffectorCollisionOptions(10, 1));
    check(budgeted.pieces.length == 1 && budgeted.merged.length == 1, "piece budget still forces a distant merge");
  }

  static function testMachineAssemblyMassBridge():Void {
    final assembly = MachineAssembly();
    assembly.addComponent("tool", BridgeMassPart(true));
    final link = Link("tool");
    MachineAssemblyMassBridge.applyToLink(assembly, link);
    check(approx(link.mass, 2, 1e-12) && approx(link.centerOfMass[0], 0.1, 1e-12) && approx(link.centerOfMass[2],
      0.05,
      1e-12),
      "MachineKit mass and centre convert to RobotKit SI units");
    check(approx(link.inertiaTensor[0], 2, 1e-12) && approx(link.inertiaTensor[1], 0.25, 1e-12)
      && approx(link.inertiaTensor[3],
      0.25,
      1e-12) && approx(link.inertiaTensor[4],
      3,
      1e-12),
      "centroidal inertia converts to row-major kg m²");
    final limits = LoadLimits(3, 0.25, 1);
    check(MachineAssemblyMassBridge.payloadViolation(assembly, limits, 0.5, 0.2, 0.2, 0.2) == null,
      "MachineKit payload is within RobotKit limits");
    check(MachineAssemblyMassBridge.payloadViolation(assembly, LoadLimits(3, 0.15, 1), 0.5, 0.2, 0.2, 0.2) != null,
      "MachineKit payload moment violates RobotKit limits");

    assembly.addBomItem({partNumber: "TUBE", description: "Tube", quantity: 1, material: "polyurethane"},
      1,
      Attached(0.1, "tool", Vector(100, 0, 50)));
    MachineAssemblyMassBridge.applyToLink(assembly, link);
    check(approx(link.mass, 2.1, 1e-12) && approx(link.centerOfMass[0], 0.1, 1e-12),
      "accounted tubing contributes to RobotKit link mass");

    final missingTensor = MachineAssembly();
    missingTensor.addComponent("declared", BridgeMassPart(false));
    var rejected = false;
    try MachineAssemblyMassBridge.applyToLink(missingTensor,
      Link("missing")) catch (error:Exception) rejected = '$error'.contains("declared");
    check(rejected, "missing declared inertia identifies the member");

    assembly.addBomItem({partNumber: "UNMODELLED-LINE", description: "line", quantity: 1, material: "steel"});
    rejected = false;
    try MachineAssemblyMassBridge.payloadViolation(assembly,
      limits, 0.5, 0.2, 0.2, 0.2) catch (error:Exception) rejected = '$error'.contains("UNMODELLED-LINE");
    check(rejected, "unaccounted BOM mass prevents a payload decision");
  }

  static function testEndEffectorBridge():Void {
    final endEffector = EndEffector();
    endEffector.addComponent("body", BridgeEndEffectorPart());
    endEffector.mount("body", "mount");
    endEffector.workingFrame("contact", "body", "contact", true);
    endEffector.workingFrame("inspection", "body", "mount");
    endEffector.addBomItem({
      partNumber: "ATTACHED-TUBE",
      description: "attached air tube",
      quantity: 1,
      material: "polyurethane"
    },
      1,
      Attached(1, "body", Vector(10, 0, 20)));

    final tool = EndEffectorBridge.toTool(endEffector, "contact");
    check(approx(tool.flangeTTcp.translation().x, 0, 1e-12) && approx(tool.flangeTTcp.translation().z,
      0.03, 1e-12) && tool.flangeTTcp.rotation().angularDistance(Quat.identity()) < 1e-9,
      "contact frame converts from connector +Y to robot +Z");
    check(approx(tool.mass, 3, 1e-12), "attached tube contributes to RobotKit tool mass");
    check(tool.massProperties != null && approx(tool.massProperties.massKg, 3, 1e-12),
      "end effector bridge preserves complete tool mass properties");
    check(tool.collision.length == 1 && switch tool.collision[0].geometry {
      case Convex(_):
        true;
      case _:
        false;
    }, "end effector emits convex hull collision by default");
    final boxTool = EndEffectorBridge.toTool(endEffector, "contact", null, null, null, true);
    final boxCorrect = switch boxTool.collision[0].geometry {
      case Box(x, y, z):
        final half = Vec3(x, y, z);
        final centre = Vec3(boxTool.collision[0].position[0],
          boxTool.collision[0].position[1],
          boxTool.collision[0].position[2]);
        centre != null && approx(centre.x,
          -0.01, 1e-6) && approx(centre.y, 0, 1e-6) && approx(centre.z, 0.015, 1e-6) && approx(half.x,
          0.01,
          1e-6) && approx(half.y,
          0.005,
          1e-6) && approx(half.z,
          0.015,
          1e-6);
      case _:
        false;
    };
    check(boxCorrect, "offset envelope box follows the actual body bounds");
    final centredBox = ToolGeometry.box(Vec3(0.01, 0.02, 0.03));
    check(centredBox[0].position[0] == 0 && centredBox[0].position[1] == 0 && centredBox[0].position[2] == 0,
      "existing flange-centred Box construction remains valid");
    final inspection = EndEffectorBridge.toTool(endEffector, "inspection");
    check(inspection.id == "inspection" && inspection.flangeTTcp.translation().norm() < 1e-12,
      "each working frame produces a separate RobotKit tool");

    final payloadEffector = EndEffector();
    payloadEffector.addComponent("body", BridgePayloadPart());
    payloadEffector.mount("body", "mount");
    payloadEffector.workingFrame("contact", "body", "mount", true);
    final payloadTool = EndEffectorBridge.toTool(payloadEffector, "contact");
    final payloadMass = payloadTool.massProperties;
    check(payloadMass != null && approx(payloadMass.centerOfMass.x, 0, 1e-12) && approx(payloadMass.centerOfMass.y,
      0,
      1e-12) && approx(payloadMass.centerOfMass.z,
      0.1,
      1e-12),
      "MachineKit +Y centre of mass becomes RobotKit +Z in metres");
    check(payloadMass != null && payloadMass.inertia != null && approx(payloadMass.inertia.xx, 1, 1e-9)
      && approx(payloadMass.inertia.yy,
      3,
      1e-9) && approx(payloadMass.inertia.zz,
      2,
      1e-9),
      "bridge rotates centroidal inertia into RobotKit axes and kg m²");

    final set = EndEffectorExample.build();
    final rebuiltSet = EndEffectorSet.fromDescription(std.wire.JsonWire
      .decode<materia.machine.robotics.EndEffectorDescription.EndEffectorSetDescription>(set.encode()).unwrap());
    for (id in ["short", "long"]) {
      final original = EndEffectorBridge.toTool(set.configuration(id), "contact", null, id + "/contact");
      final restored = EndEffectorBridge.toTool(rebuiltSet.configuration(id), "contact", null, id + "/contact");
      check(approx(original.flangeTTcp.translation().x, restored.flangeTTcp.translation().x, 1e-12)
        && approx(original.flangeTTcp.translation().y,
        restored.flangeTTcp.translation().y,
        1e-12) && approx(original.flangeTTcp.translation().z,
        restored.flangeTTcp.translation().z,
        1e-12) && approx(original.mass,
        restored.mass,
        1e-12),
        "saved EOAT configuration changes RobotKit TCP or mass");
      final originalBounds = ToolGeometry.bounds(original.collision);
      final restoredBounds = ToolGeometry.bounds(restored.collision);
      check(approx(originalBounds.centre.x, restoredBounds.centre.x, 1e-12) && approx(originalBounds.centre.y,
        restoredBounds.centre.y,
        1e-12) && approx(originalBounds.centre.z,
        restoredBounds.centre.z,
        1e-12) && approx(originalBounds.halfExtents.x,
        restoredBounds.halfExtents.x,
        1e-12) && approx(originalBounds.halfExtents.y,
        restoredBounds.halfExtents.y,
        1e-12) && approx(originalBounds.halfExtents.z,
        restoredBounds.halfExtents.z,
        1e-12),
        "saved EOAT configuration changes RobotKit collision bounds");
    }
    final shortTool = EndEffectorBridge.toTool(set.configuration("short"), "contact", null, "short/contact");
    final longTool = EndEffectorBridge.toTool(set.configuration("long"), "contact", null, "long/contact");
    check(shortTool.id == "short/contact" && longTool.id == "long/contact" && shortTool.id != longTool.id,
      "configuration-qualified RobotKit tool IDs are distinct");
    final hullBounds = ToolGeometry.bounds(shortTool.collision);
    check(hullBounds.centre.z - hullBounds.halfExtents.z >= -0.001
      && hullBounds.centre.z + hullBounds.halfExtents.z <= shortTool.flangeTTcp.translation().z + 0.001,
      "tool pieces stay forward within tessellation clearance");
    final tcpX = shortTool.flangeTTcp.transformVectorVec(Vec3(1, 0, 0));
    check(approx(tcpX.x, 1, 1e-9) && approx(tcpX.y, 0, 1e-9) && approx(tcpX.z, 0, 1e-9),
      "cup TCP X retains the flange locating-pin direction");
    final shortBox = EndEffectorBridge.toTool(set.configuration("short"),
      "contact",
      null,
      "short/contact-box",
      null,
      true);
    final forwardBox = switch shortBox.collision[0].geometry {
      case Box(x, y, z):
        final half = Vec3(x, y, z);
        final centre = Vec3(shortBox.collision[0].position[0],
          shortBox.collision[0].position[1],
          shortBox.collision[0].position[2]);
        centre != null && approx(centre.z - half.z, 0, 1e-6) && approx(centre.z + half.z,
          shortTool.flangeTTcp.translation().z,
          1e-6);
      case _:
        false;
    };
    check(forwardBox, "adapter, frame and cup collision box spans flange to contact only");

    final link = Link("end-effector");
    MachineAssemblyMassBridge.applyToLink(endEffector, link);
    check(approx(link.mass, 3, 1e-12) && approx(link.centerOfMass[0], -2.0 / 300.0, 1e-12)
      && approx(link.centerOfMass[2],
      2.0 / 300.0,
      1e-12),
      "link mass and attached tube centre use the mount frame in metres");
    check(link.inertiaTensor[2] < 0 && link.inertiaTensor[6] < 0,
      "attached tube contributes rotated off-diagonal inertia");

    final fixture = buildUR5Fixture();
    final manipulator = fixture.arm.withTool(tool.flangeTTcp);
    final q = [0.2, -0.4, 0.3, 0.1, -0.2, 0.15];
    final flangePose = fixture.arm.forwardKinematics(q);
    final expected = flangePose.transformPointVec(Vec3(0, 0, 0.03));
    final tcp = manipulator.tcpPose(q);
    check(approx(tcp.translation().x, expected.x, 1e-9) && approx(tcp.translation().y, expected.y, 1e-9)
      && approx(tcp.translation().z,
      expected.z,
      1e-9),
      "Manipulator.tcpPose places the cup contact at the mounted tool offset");
  }

  static function testSuctionCapacityBridge():Void {
    final effector = EndEffector();
    effector.addComponent("generator", VacuumGenerator(60));
    effector.addComponent("cup", SuctionCup(40, 18, Math.PI * 18 * 18, 5));
    effector.mount("generator", "mount");
    effector.addMate("cup-mount", "fixed", "generator", "mount", "cup", "mount");
    effector.connectPorts("vacuum-cup", "generator", "vacuum", "cup", "vacuum");
    effector.exposePort("air", "generator", "air");
    final grip = SuctionCapacityBridge.toGrip(effector, "cup", 50, 0.5, 2);
    check(approx(grip.effectiveAreaM2, Math.PI * 18 * 18 * 1e-6, 1e-12) && approx(grip.flangeTCup.translation().z,
      0.018,
      1e-9) && approx(grip.normalCapacityN(),
      50 * Math.PI * 18 * 18 * 1e-3,
      1e-9),
      "suction bridge converts cup contact and measured area to RobotKit");
    check(effector.upstreamChain("cup", "vacuum").contains("generator/vacuum"),
      "suction bridge follows the actual vacuum service chain");
    var rejected = false;
    try SuctionCapacityBridge.toGrip(effector,
      "cup", 70, 0.5, 2) catch (error:Exception) rejected = '$error'.contains("rating");
    check(rejected, "cup vacuum cannot exceed upstream generator rating");
  }

  static function testSchmalzEndEffector():Void {
    final effector = SchmalzEndEffectorExample.build();
    check(effector.validate().length == 0
      && effector.billOfMaterials().lines().count(line -> line.partNumber.startsWith("10.07.09.00001-L")) == 1,
      "catalog EOAT validates with its hose and matching fitting");
    final grip = SuctionCapacityBridge.toGrip(effector, "cup", 60, 0.5, 2);
    check(approx(grip.normalCapacityN(), 69, 1e-9), "Schmalz theoretical force yields the documented area at 60 kPa");
    final tool = EndEffectorBridge.toTool(effector, "contact");
    check(tool.mass > 0.038 && tool.flangeTTcp.translation().z > 0.1,
      "catalog parts and hose contribute to the robot tool mass and TCP");
    final load = WorkpieceLoad("panel", MassProperties(1, Vec3.zero(), Inertia3.zero()), grip.flangeTCup);
    final down = Transform3.from(Vec3.zero(), Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI));
    final resting = SuctionMotionSample(down, Vec3.zero());
    final accelerated = SuctionMotionSample(down, Vec3(15, 0, 0));
    check(SuctionCapacityChecker.checkPath(load, grip, [resting]).safe && !SuctionCapacityChecker.checkPath(load,
      grip,
      [resting, accelerated]).safe,
      "catalog cup holds the static sample and rejects excessive sideways acceleration");
  }
}

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillCrossSaddle;
import materia.machine.milling.MillGuidedXYStage;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillXYStage;
import materia.machine.milling.MillXYStageIntegrity;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillYNutDesignChecks;
import materia.machine.milling.MillYNutMount;
import materia.machine.milling.MillingComponents;
import materia.machine.motion.BallScrew;
import materia.machine.testing.AxisBuilderChecks;

class MillXYStageChecks {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6, '$label ($a vs $b)');

  public static function main():Void {
    final capacity = MillCapacityLayout();
    final large = MillGuidedXYStage(capacity.guidedXY());
    large.validate();
    check(large.table.parameterNumber("width") == capacity.tableWidth, "shared table keeps VMC width");
    check(large.table.parameterNumber("thickness") == capacity.tableThickness, "shared table keeps VMC thickness");
    check(large.saddle.parameterNumber("width") == capacity.saddleWidth, "shared saddle keeps VMC width");
    check(large.saddle.parameterNumber("blockClearance") == 6.6, "HG25 saddle uses M6 clearance rather than M4");
    check(large.saddle.values().boolean("ribbed") && !large.saddle.values().boolean("motorPocket"),
      "VMC ribs do not invent a Small drive pocket");
    final largeModel = AssemblyModel("mm");
    large.addTo(largeModel, "");
    final largeState = AssemblyState(largeModel.definition("shared-cross-slide"));
    for (x in [-capacity.xTravel / 2, 0, capacity.xTravel / 2]) {
      for (y in [
        -capacity.yTravel / 2,
        0,
        capacity.yTravel / 2
      ]) {
        largeState.setJoint("x", x);
        largeState.setJoint("y", y);
        largeState.forwardKinematics();
        final table = largeState.worldPose("table");
        final saddle = largeState.worldPose("saddle");
        near(table.x, -x, "VMC shared table X");
        near(table.y, capacity.spindleY - y, "VMC shared table Y");
        near(table.z, capacity.tableBottom, "VMC preserved table datum");
        near(saddle.x, 0, "VMC saddle independent of X");
      }
    }
    final sharedParts:Array<materia.machine.component.MachineComponent> = [large.saddle, large.table];
    for (c in sharedParts) {
      final part = c.geometry();
      check(part.valid() && part.solidCount() == 1, "shared VMC cross slide has connected valid geometry");
      part.close();
    }
    final restoredLarge = MachineAssembly.decode(large.encode(), MillingComponents.registry());
    restoredLarge.validate();
    final restoredTable = restoredLarge.components().filter(row -> row.id == "table")[0].component;
    near(restoredTable.parameterNumber("width"), capacity.tableWidth, "VMC table width survives assembly persistence");
    near(restoredTable.parameterNumber("thickness"),
      capacity.tableThickness,
      "VMC deck thickness survives assembly persistence");
    near(restoredTable.connector("top").frame.z,
      capacity.tableThickness,
      "restored table top connector follows deck thickness");
    final enlarged = MillCapacityLayout(500, 350, 450);
    final larger = MillGuidedXYStage(enlarged.guidedXY());
    larger.validate();
    near(larger.table.parameterNumber("width"), 800, "larger travel derives table width through the same builder");
    AxisBuilderChecks.run();
    assertions += MillDesignCheckTests.run();
    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final z = MillFramePreview.zLayout(reference,
      f);
    final l = MillXYStageLayout(f,
      z.spindleY, BenchMill.RAIL);
    final axis = MillXYStage(l);
    final frame = BenchMillFrame.create(f,
      z,
      l);
    axis.validate();
    frame.validate();
    // Rail plane, two HGH15CA carriage blocks (28 mm each in the sourced catalogue), saddle, riser and 40 mm table.
    near(l.tableTop, 444, "stack height");
    near(f.yRailSpacing, 220, "broad Y guide stance");
    near(l.xRailSpacing, 160, "X guides support separated table ribs");
    check(2 * l.yBlockSpan > 80, "Y saddle has a longer guide footprint");
    near(l.xMotorZ, 288, "X return drive independent of lowered Y shaft");
    near(l.yScrewZ, l.saddleBottom, "Y screw at saddle underside between rails");
    near(axis.axisOvertravel("x"), l.xOvertravel, "X bearing/guide overrun limit");
    near(axis.axisOvertravel("y"), l.yOvertravel, "Y bearing overrun limit");
    for (m in axis.components()) {
      final p = m.component.geometry();
      check(p.valid() && p.solidCount() == 1, 'connected valid solid ${m.id}');
      p.close();
    }
    final restored = MachineAssembly.decode(axis.encode(), MillingComponents.registry());
    restored.validate();
    check(restored.components().length == axis.components().length, "all stage recipes roundtrip");
    check(restored.designRequirements().length == axis.designRequirements().length,
      "all design requirements roundtrip");
    materia.machine.structural.AssemblyDesignChecks.check(restored).throwIfErrors();
    check(true, "reloaded stage passes generic interface and service checks");
    for (assembly in [cast(axis, MachineAssembly), restored]) {
      final model = AssemblyModel("mm");
      assembly.addTo(model, "");
      final state = AssemblyState(model.definition("xy-stage"));
      for (ix in 0...11) {
        for (iy in 0...11) {
          final x = -l.xHalfTravel + ix * 2 * l.xHalfTravel / 10;
          final y = -l.yHalfTravel + iy * 2 * l.yHalfTravel / 10;
          state.setJoint("x", x);
          state.setJoint("y", y);
          state.forwardKinematics();
          final table = state.worldPose("table");
          final saddle = state.worldPose("saddle");
          final motorX = state.worldPose("motorX");
          final motorY = state.worldPose("motorY");
          near(table.x, -x, "table follows X");
          near(table.y, l.centreY - y, "table follows Y");
          near(table.z, l.tableBottom, "table stays level");
          near(saddle.x, 0, "saddle independent of X");
          near(saddle.y, l.centreY - y, "saddle follows Y");
          near(motorX.x, MillXYStageLayout.X_MOTOR_FACE, "X motor independent of X");
          near(motorX.y, l.centreY - y, "X drive rides saddle");
          near(motorY.y, l.yMotorFace, "Y motor remains fixed");
          near(state.joint("motorX-turn"), -state.joint("screwX-turn"), "opposed motor axis follows return belt");
          near(state.joint("screwX-turn"), l.nut.rotationFor(-x), "X screw signed lead");
          near(state.joint("screwY-turn"), l.nut.rotationFor(y), "Y screw signed lead");
        }
      }
    }
    final poses:Map<String, AssemblyFrame> = axis.solvedPoses();
    final cache = PosedParts();
    final pairs = [
      ["fixedBearingY", "fixedPedestalY"],
      ["floatingBearingY", "floatingPedestalY"],
      ["motorMountY", "fixedPedestalY"],
      ["motorY", "motorMountY"],
      ["fixedBearingX", "fixedPedestalX"],
      ["floatingBearingX", "floatingPedestalX"],
      ["motorMountX", "saddle"],
      ["motorX", "motorMountX"],
      ["nutY", "nutBracketY"],
      ["nutBracketY", "saddle"],
      ["nutX", "nutBracketX"],
      ["nutBracketX", "table"],
      ["saddle", "blockY0"],
      ["table", "blockX0"],
      ["fixedPedestalX", "saddle"],
      ["floatingPedestalX", "saddle"],
      ["motorCoverX", "motorMountX"]
    ];
    for (i in 1...4) {
      pairs.push(["saddle", "blockY" + i]);
      pairs.push(["table", "blockX" + i]);
    }
    function requirePose(id:String):AssemblyFrame {
      final pose = poses.get(id);
      if (pose == null) throw 'Missing pose $id';
      return pose;
    }
    for (pair in pairs) {
      final a = cache.posed(axis.component(pair[0]), requirePose(pair[0]));
      final b = cache.posed(axis.component(pair[1]), requirePose(pair[1]));
      near(a.distance(b), 0, 'supported contact $pair');
      final common = a.intersect(b);
      near(common.volume(), 0, 'no overlap at $pair');
      common.close();
      a.close();
      b.close();
    }
    for (id in ["motorX", "motorShaftX", "motorPulleyX", "screwPulleyX", "beltX"]) {
      near(cache.overlap(axis.component(id), requirePose(id), axis.saddle, requirePose("saddle")),
        0,
        'return drive clears saddle: $id');
    }
    final motorBody = cache.posed(axis.component("motorX"), requirePose("motorX"));
    check(l.motor.designation == "ELM2H-0400LA60F", "X uses the actual Leadshine catalog motor");
    near(cache.overlap(axis.component("motorX"),
      requirePose("motorX"),
      axis.component("motorMountX"),
      requirePose("motorMountX")),
      0,
      "X pilot recess clears catalog motor");
    check(MillXYStageLayout.X_BELT_PLANE + 15 <= MillXYStageLayout.X_MOTOR_FACE - l.motor.spec.pilotHeight,
      "Pulley clears motor pilot");
    check(MillXYStageLayout.X_BELT_PLANE + 15 - l.xScrewStart >= BallScrew.JOURNAL_DIAMETER * 0.75,
      "X screw engages at least 0.75 journal diameters of pulley bore");
    final saddleBody = cache.posed(axis.saddle, requirePose("saddle"));
    final rebuiltSaddle = cache.posed(restored.components().filter(m -> m.id == "saddle")[0].component,
      requirePose("saddle"));
    for (i in 0...4) {
      for (hole in 1...5) {
        final point = F.compose(requirePose('blockY$i'), l.block.connector('mount$hole').frame);
        final sy = point.y < l.centreY ? -1 : 1;
        final stem = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(2.5,
          l.saddleBottom + 14, l.saddleBottom + MillCrossSaddle.WRENCH_HEIGHT, point.x, point.y));
        final handle =
          materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(point.x,
          point.y, l.saddleBottom + MillCrossSaddle.WRENCH_HEIGHT), materia.cad.modeling.Vector(0, sy, 0), 2.5, 0,
          l.saddleDepth / 2 - Math.abs(point.y - l.centreY) + 40));
        for (tool in [stem, handle]) {
          for (body in [saddleBody, rebuiltSaddle, motorBody]) {
            final overlap = tool.intersect(body);
            near(overlap.volume(), 0, "Y block has side-entry Allen-key access");
            overlap.close();
          }
          tool.close();
        }
        final topProbe = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(2.5, l.xRailPlane - 10,
          l.xRailPlane + 1, point.x, point.y));
        final topCommon = topProbe.intersect(saddleBody);
        check(topCommon.volume() > 1, "Y block access leaves closed top deck");
        topCommon.close();
        topProbe.close();
        final bolt = requirePose('blockYBolt$i-$hole');
        near(bolt.z - MillCrossSaddle.BLOCK_SCREW_LENGTH, l.saddleBottom - 4, "M4 screw engages 4 mm of block thread");
      }
    }
    motorBody.close();
    saddleBody.close();
    rebuiltSaddle.close();
    final adapter = cache.posed(axis.component("nutBracketY"), requirePose("nutBracketY"));
    final rebuiltAdapter = cache.posed(restored.components().filter(m -> m.id == "nutBracketY")[0].component,
      requirePose("nutBracketY"));
    near(rebuiltAdapter.volume(),
      adapter.volume(),
      "registered adapter, service slot and pilots survive recipe rebuild");
    rebuiltAdapter.close();
    final nutBody = cache.posed(axis.component("nutY"), requirePose("nutY"));
    final nutSaddle = cache.posed(axis.saddle, requirePose("saddle"));
    final legacyAdapter =
      cache.posed(MillYNutMount(materia.machine.component.ComponentValues().setBoolean("reinforced", true)),
      requirePose("nutBracketY"));
    // Isolate the old grease-bore defect from the current motor-pocket redesign.
    final legacySaddle = axis.saddle.values().setBoolean("nutServiceAccess", false).setBoolean("motorPocket", false);
    final oldHost = MillCrossSaddle(legacySaddle).geometry();
    final ring = materia.machine.component.PartRecordings.evaluate(b -> b.cutAll(b.cylinderZ(8, 36, 76, 0,
      -l.saddleDepth / 2 + 5), [b.cylinderZ(5, 35, 77, 0, -l.saddleDepth / 2 + 5)]));
    final rejected = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.material(rejected, "old grease bore minimum 3 mm wall", ring, oldHost);
    check(rejected.hasErrors(), "actual tangent grease bore fails minimum wall check");
    ring.close();
    oldHost.close();
    final saddleBase = axis.saddle.geometry();
    final notchTool = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(10, 24, 81, 0,
      -l.saddleDepth / 2 + 6));
    final badNotch = saddleBase.subtract(notchTool);
    saddleBase.close();
    notchTool.close();
    final railLand = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-l.xRailLength / 2,
      l.xRailLength / 2, -l.xRailSpacing / 2 - l.block.spec.railWidth / 2,
      -l.xRailSpacing / 2 + l.block.spec.railWidth / 2, 77, 80));
    final railSupport = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.material(railSupport, "rail mounting land", railLand, badNotch);
    check(railSupport.hasErrors(), "over-deep service notch is rejected beneath X rail mounting land");
    railLand.close();
    badNotch.close();
    final front = requirePose("nutBracketY");
    final blockedGrease = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-5, 5, front.y - 57.5,
      front.y + 7.5, l.saddleBottom + 27.1, l.saddleBottom + 100));
    final blockedAccess = materia.machine.assembly.Diagnostics();
    materia.machine.design.DesignChecks.access(blockedAccess,
      "front grease approach",
      blockedGrease,
      [{id: "old adapter", part: legacyAdapter}]);
    check(blockedAccess.hasErrors(), "old closed adapter rejects front grease tool approach");
    blockedGrease.close();
    legacyAdapter.close();
    final nutPose = requirePose("nutY");
    near(nutPose.x, 0, "Y nut remains centered between guide rails");
    near(nutPose.z, l.yScrewZ, "Y nut stays coaxial with the screw");
    final mountPose = requirePose("nutBracketY");
    for (member in axis.components()) {
      if (member.id.startsWith("nutBracketYBolt") || member.id.startsWith("nutYBolt")) {
        final bolt = cache.posed(member.component, requirePose(member.id));
        final parent = member.id.startsWith("nutYBolt") ? nutBody : adapter;
        near(bolt.distance(parent), 0, "Y nut fastener has a physical bearing seat");
        final common = bolt.intersect(parent);
        near(common.volume(), 0, "Y nut fastener clears its clamped part");
        common.close();
        bolt.close();
        check(!MillXYStageIntegrity.yFixed(member.id), "Y nut fasteners belong to moving saddle");
        if (member.id.startsWith("nutYBolt")) {
          final screw = cast(member.component, materia.machine.standard.SocketHeadCapScrew);
          near(screw.length - l.nut.flangeThickness, 6, "nut flange screw engages six millimetres of steel");
          check(screw.length - l.nut.flangeThickness < MillYNutMount.NUT_THREAD_DEPTH,
            "nut screw cannot bottom in blind adapter tap");
        }
      }
    }
    for (p in MillYNutMount.anchors()) {
      final tool =
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(p.x, 0,
        l.saddleBottom + p.y), materia.cad.modeling.Vector.Y(), 3, mountPose.y - 70, mountPose.y - 9));
      for (body in [adapter, nutBody]) {
        final common = tool.intersect(body);
        near(common.volume(), 0, "front key reaches recessed saddle bolt");
        common.close();
      }
      tool.close();
    }
    final grease = F.compose(requirePose("nutY"), l.nut.connector("lubricator").frame);
    final access = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(4, grease.z + 3.1,
      l.xRailPlane + 20,
      grease.x, grease.y));
    for (body in [nutSaddle, adapter]) {
      final greaseCommon = access.intersect(body);
      near(greaseCommon.volume(), 0, "grease coupler reaches fitting through central passage and locating lip");
      greaseCommon.close();
    }
    final serviceModel = AssemblyModel("mm");
    axis.addTo(serviceModel, "");
    final serviceState = AssemblyState(serviceModel.definition("nut-service"));
    serviceState.setJoint("x", l.xHalfTravel);
    serviceState.forwardKinematics();
    for (id in ["railXFront", "railXRear", "blockX0", "blockX1", "blockX2", "blockX3"]) {
      final part = cache.posed(axis.component(id), serviceState.worldPose(id));
      final common = access.intersect(part);
      near(common.volume(), 0, "grease tool clears guides with X parked for service");
      common.close();
      part.close();
    }
    access.close();
    adapter.close();
    nutBody.close();
    nutSaddle.close();
    near(cache.overlap(axis.component("nutY"), requirePose("nutY"), axis.saddle, requirePose("saddle")),
      0,
      "nut body and fitting clear underside saddle tunnel");
    for (id in ["motorShaftX", "motorPulleyX", "screwPulleyX", "beltX", "motorMountX", "fixedBearingX"]) {
      near(cache.overlap(axis.component(id), requirePose(id), axis.component("motorCoverX"),
        requirePose("motorCoverX")),
        0,
        'return hood clears $id');
    }
    for (id in ["motorX", "motorY", "motorCoverX", "motorCoverY"]) {
      final b = cache.box(axis.component(id), requirePose(id));
      check(b.minX >= -f.baseWidth / 2 && b.maxX <= f.baseWidth / 2, 'drive stays inside base width: $id');
      final travel = id.contains("X") ? l.yHalfTravel : 0;
      check(b.minY - travel >= f.front && b.maxY + travel <= f.rear + (id == "motorCoverY" ? 4 : 0),
        'drive stays inside base depth over full Y stroke: $id');
    }
    cache.close();
    final audit = MillXYStageIntegrity.check(axis, frame);
    audit.throwIfErrors();
    check(!audit.hasErrors(), "continuous full Cartesian stroke audit");
    final blockedService = MillXYStage(l);
    blockedService.addComponent("greaseHandlingObstruction",
      MillPanel(10, 10, 10),
      F.translation(0, l.centreY - l.saddleDepth / 2 - 50, l.saddleBottom + 90));
    final serviceAudit = MillYNutDesignChecks.check(blockedService, frame);
    check(serviceAudit.items.any(item -> item.code == "design.access-blocked"
      && item.subject.contains("grease connector handling")
      && item.subject.contains("greaseHandlingObstruction")),
      "production service audit rejects blocked connector handling space");
    final uncut = MillXYStageIntegrity.check(axis, BenchMillFrame.create(f, z));
    check(uncut.hasErrors(), "missing bearing steel seats rejected");
    check(uncut.items.any(item -> item.code == "mill-xy.full-stroke-collision"),
      "unrecessed frame collides with raised Y drive");
    near(l.yHalfTravel * 2, 160, "usable Y travel increases with table coverage retained");
    near(l.tableDepth / 2 - l.yHalfTravel, 25, "tool axis retains table-edge margin at both stops");
    near(f.columnFront - l.block.spec.railHeight - (l.centreY + l.yHalfTravel + l.tableDepth / 2),
      3,
      "rear table clears lower Z rails");
    check(l.yScrewZ + 33 + l.clearance <= l.yBayTop, "motor cage fits below base roof");
    check(l.yBayTop > f.railPlane, "motor bay enters column sole above base");
    final blocked = BenchMillFrame.create(f, z, l);
    blocked.addComponent("obstruction", MillPanel(20, 20, 20), F.translation(0, l.centreY, l.tableBottom + 5));
    final blockedAudit = MillXYStageIntegrity.check(axis, blocked);
    check(blockedAudit.items.any(item -> item.code == "mill-xy.full-stroke-collision"),
      "audit detects an actual obstructed XY sweep");
    final extractionBlocked = BenchMillFrame.create(f, z, l);
    extractionBlocked.addComponent("extractionObstruction",
      MillPanel(20, 20, 20),
      F.translation(0, l.yServiceRear + 20, l.yScrewZ - 10));
    final clearService = materia.machine.assembly.AssemblyIntegrity.service(MillFramePreview.concept(reference, frame));
    check(clearService.errors().length == 0,
      "rear motor withdrawal is clear: " + [for (e in clearService.errors()) e.subject + ": " + e.message].join("; "));
    final extractionAudit = materia.machine.assembly.AssemblyIntegrity.service(MillFramePreview.concept(reference,
      extractionBlocked));
    check(extractionAudit.errors().any(item -> item.code == "integrity.service.xyStage/yMotorWithdrawal"
      && item.message.contains("extractionObstruction")),
      "service check rejects blocked rear motor withdrawal: "
      + [for (e in extractionAudit.errors()) e.message].join("; "));
    final concept = MillFramePreview.concept(reference, frame);
    final model = AssemblyModel("mm");
    concept.addTo(model, "");
    final state = AssemblyState(model.definition("xyz-mill"));
    state.setJoint("xyStage/x", 125);
    state.setJoint("xyStage/y", 75);
    state.setJoint("zAxis/z", -250);
    state.forwardKinematics();
    near(state.worldPose("xyStage/table").x, -125, "integrated X");
    near(state.worldPose("xyStage/table").y, l.centreY - 75, "integrated Y");
    near(state.worldPose("zAxis/head").z, z.headBottom - 250, "integrated Z");
    println('Mill XY stage: $assertions assertions passed');
  }
}

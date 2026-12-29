import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillFrameLayout;
import materia.machine.structural.FoundationIntegrity;

/** Check real solid partitioning, solved mating datums and recipe persistence. */
class MillFrameChecks {
  static var assertions = 0;
  static function check(value:Bool, label:String):Void {
    assertions++;
    if (!value) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6, '$label ($a vs $b)');
  static function requirePose(poses:Map<String, AssemblyFrame>, id:String):AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw 'Missing pose $id';
    return pose;
  }
  static function rejects(action:() -> Void, label:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, label);
  }
  public static function main():Void {
    final reference = BenchMill(false, false);
    final layout = MillFramePreview.layout(reference);
    final z = MillFramePreview.zLayout(reference, layout);
    final xy = materia.machine.milling.MillXYStageLayout(layout,
      z.spindleY,
      BenchMill.RAIL);
    check(reference.checkGroups().items.length == 0, "legacy mill fully grouped");
    final referenceGroups = reference.functionalGroups();
    for (id in ["railXFront", "table", "screwX", "motorX", "motorXEncoder"]) {
      final group = referenceGroups.get(id);
      check(group != null && group.startsWith("X axis"), "legacy X function owns " + id);
    }
    // Envelope regression: shorten the front without moving the spindle or column.
    near(layout.yRailStart, -270, "compact front rail datum");
    near(layout.yRailLength, 410, "rails sized from stroke and support envelopes");
    near(layout.baseDepth, 805, "base follows compact rail start");
    near(xy.yHalfTravel * 2, layout.yTravel.stroke, "shared Y stroke");
    check(xy.yOvertravel >= layout.yTravel.overtravel, "reserved Y overtravel survives shortening");
    for (stroke in [120.0, 160]) {
      final travel = materia.machine.milling.MillYTravel(stroke);
      final sized = MillFramePreview.layout(reference, travel);
      final stage = materia.machine.milling.MillXYStageLayout(sized, z.spindleY, BenchMill.RAIL);
      near(stage.tableDepth, stroke + 50, "table grows with working travel");
      near(stage.yHalfTravel * 2, stroke, "stage uses requested working travel");
      check(stage.yOvertravel >= travel.overtravel, "configured travel retains overrun");
      check(sized.baseDepth <= layout.baseDepth, "smaller stroke does not grow the base");
    }
    rejects(() -> materia.machine.milling.MillYTravel(Math.NaN), "reject nonfinite Y stroke");
    rejects(() -> materia.machine.milling.MillYTravel(0), "reject zero Y stroke");
    rejects(() -> MillFramePreview.layout(reference, materia.machine.milling.MillYTravel(240)),
      "larger travel requires more spindle reach, not just longer rails");
    // A longer-reach variant can use the same sizing rule for a larger stroke.
    final largerTravel = materia.machine.milling.MillYTravel(240);
    final largerCentre = z.spindleY - 80;
    final guide = materia.machine.motion.LinearRailBlock.metric(BenchMill.RAIL);
    final largerStart = largerTravel.railStart(largerCentre, guide);
    final largerFrame = MillFrameLayout({
      yRailSpacing: layout.yRailSpacing,
      yRailStart: largerStart,
      yRailLength: largerTravel.railEnd(largerCentre, guide) - largerStart,
      columnFront: layout.columnFront,
      columnHeight: layout.columnHeight,
      zRailSpacing: layout.zRailSpacing,
      zRailStart: layout.zRailStart,
      zRailLength: layout.zRailLength
    },
      {yTravel: largerTravel, frontExtension: largerTravel.frontExtension});
    final largerStage = materia.machine.milling.MillXYStageLayout(largerFrame, largerCentre, BenchMill.RAIL);
    near(largerStage.yHalfTravel * 2, 240, "larger travel fits with deliberately increased spindle reach");
    check(largerStage.yOvertravel >= largerTravel.overtravel, "larger travel retains overrun");
    check(largerFrame.baseDepth > layout.baseDepth, "larger working envelope grows the structure");
    final frame = BenchMillFrame.create(layout, z, xy);
    frame.validate();
    check(frame.column.postCureLocations().length > 0, "foundation grouping exercises post-cure members");
    for (foundation in [frame.base, frame.column]) {
      final grouping = FoundationIntegrity.checkGroups(foundation);
      check(!grouping.hasErrors(), "mill foundation members all grouped: "
        + [for (item in grouping.items) item.message].join("; "));
      final groups = foundation.functionalGroups();
      for (insert in foundation.postCureLocations()) {
        check(groups.get(insert.id) == materia.machine.structural.MineralFoundation.purposeGroup(insert.purpose),
          "mill post-cure member uses its installation purpose " + insert.id);
      }
    }
    println("Foundation grouping: bench-mill post-cure members " + frame.column.postCureLocations().length
      + " passed");
    check(frame.checkGroups().items.length == 0, "cast frame fully grouped");
    final sourceDesign = materia.machine.structural.AssemblyDesignChecks.check(frame);
    check(!sourceDesign.hasErrors(),
      "Source joint and threaded steel design: "
      + sourceDesign.items.map(item -> item.code + ": " + item.message).join("; "));
    final poses = frame.solvedPoses();
    for (foundation in [frame.base, frame.column]) {
      check(!FoundationIntegrity.check(foundation).hasErrors(), "nominal insert planes");
      // Its mass comes from the analytic casting volume; the column also cuts post-cure receivers in service.
      for (stage in [
        materia.casting.InsertStages.InsertStage.BeforeCasting,
        materia.casting.InsertStages.InsertStage.Service
      ]) {
        materia.machine.structural.CastingVolumeAgreement
          .check(materia.machine.structural.MineralCasting(foundation.body.values()
          .copy().setToken("buildStage", stage)), (foundation == frame.base ? "mill base " : "mill column ") + stage);
        check(true, "analytic casting volume agrees with the solid");
      }
      final lifting = foundation.insertLocations().filter(row -> row.part.parameterToken("role")
        == materia.casting.InsertSpec.InsertRole.LiftingMount);
      check(lifting.length == 4, "four declared source lifting connections");
      for (row in lifting) {
        println("LIFT-SOURCE " + (foundation
          == frame.base ? "base/" : "column/") + row.id + " XYZ=" + row.pose.x + "," + row.pose.y + "," + row.pose.z);
      }
      final designs = [for (row in lifting) materia.tooling.ToolingCodec
        .canonical(materia.casting.InsertSpec.InsertSpecCodec.record(row.part.insertSpec()))];
      check(!designs.any(design -> design != designs[0]),
        "one lifting part per casting, without mirrored drilling patterns");
      final diameters:Array<Float> = [];
      for (row in foundation.insertLocations()) {
        for (hole in row.part.insertSpec().holes) {
          if (row.part.parameterToken("role")
            == materia.casting.InsertSpec.InsertRole.LiftingMount && hole.id == "fixing") {
            near(hole.frame.x, 0, "lifting service thread is centred in its blank X");
            near(hole.frame.y, 0, "lifting service thread is centred in its blank Y");
          }
        }
        if (row.part.insertSpec().anchorage is Bolted(_, anchors)) {
          for (anchor in anchors) diameters.push(anchor.screw.thread.majorDiameter);
        }
      }
      check(diameters.length > 0 && !diameters.any(diameter -> diameter != diameters[0]),
        "one shop-declared anchor diameter per casting");

      final body = foundation.body.geometry();
      check(body.valid() && body.solidCount() == 1, "casting remains one connected valid solid");
      final locations = foundation.solvedPoses();
      final cache = PosedParts();
      defer cache.close();
      for (row in foundation.insertLocations()) {
        final steel = cache.posed(row.part, requirePose(locations, row.id));
        final common = body.intersect(steel);
        near(common.volume(), 0, 'no double-counted steel ${row.id}');
        common.close();
        steel.close();
      }
      check(foundation.castingByWeight().kg > 0, "casting mass available");
      body.close();
    }
    for (side in ["Left", "Right"]) {
      final railY = F.compose(requirePose(poses, 'base/railY$side'),
        frame.base.components().filter(m -> m.id == 'railY$side')[0].component.connector("top").frame);
      near(railY.z, layout.railPlane, "Y steel mounting height");
      final railZ = F.compose(requirePose(poses, 'column/railZ$side'),
        frame.column.components().filter(m -> m.id == 'railZ$side')[0].component.connector("top").frame);
      near(railZ.y, layout.columnFront, "Z steel mounting face");
      final normal = F.transformVector(railZ, 0, 1, 0);
      near(normal.y, -1, "Z mounting normal");
      for (end in ["Front", "Rear"]) {
        final id = side + end;
        final lowerSteel = frame.base.components().filter(m -> m.id == 'column$id')[0].component;
        final upperSteel = frame.column.components().filter(m -> m.id == 'foot$id')[0].component;
        final lower = F.compose(requirePose(poses, 'base/column$id'), lowerSteel.connector("top").frame);
        final upper = F.compose(requirePose(poses, 'column/foot$id'), upperSteel.connector("top").frame);
        final lowerSpec = frame.base.insertLocations().filter(row -> row.id == 'column$id')[0].part.insertSpec();
        final upperSpec = frame.column.insertLocations().filter(row -> row.id == 'foot$id')[0].part.insertSpec();
        final lowerHole = lowerSpec.holes.filter(hole -> hole.id == "fixing")[0];
        final upperHole = upperSpec.holes.filter(hole -> hole.id == "fixing")[0];
        final lowerAxis = F.compose(requirePose(poses, 'base/column$id'), lowerHole.frame);
        final upperAxis = F.compose(requirePose(poses, 'column/foot$id'), upperHole.frame);
        near(lowerAxis.x, upperAxis.x, "column fixing axes X");
        near(lowerAxis.y, upperAxis.y, "column fixing axes Y");
        final a = F.transformVector(lowerAxis, 0, 0, 1);
        final b = F.transformVector(upperAxis, 0, 0, 1);
        near(a.x * b.x + a.y * b.y + a.z * b.z, -1, "opposed fixing-hole entry axes");
        final clampPose = requirePose(poses, 'columnBolt$id');
        final farFace = F.transformPoint(upperAxis, 0, 0, upperHole.depth);
        near(clampPose.x, farFace.x, "clamp head uses fixing-hole exit X");
        near(clampPose.y, farFace.y, "clamp head uses fixing-hole exit Y");
        near(clampPose.z, farFace.z, "clamp head uses fixing-hole exit Z");
        near(upper.z - lower.z, layout.columnJointGapMm, "column steel pair declared grout gap");
        final plate = frame.base.components().filter(member -> member.id == 'foot$id')[0].component;
        final foot = F.compose(requirePose(poses, 'base/foot$id'), plate.connector("top").frame);
        near(foot.z, layout.footPockets ? frame.casting.footRoof : 0, "foot steel plane");
      }
    }
    final insertState = materia.cad.modeling.AssemblyState(frame.definition());
    check(!frame.column.insertLocations().any(row -> row.id.startsWith("drive")),
      "Z bearing regions are not extra physical inserts");
    for (side in ["Left", "Right"]) {
      final id = 'railZ$side';
      final member = frame.column.insertLocations().filter(row -> row.id == id)[0].part;
      final stock = materia.casting.InsertSpec.InsertBodyCodec.box(member.insertSpec().body, id);
      near(stock.depth,
        layout.zRailStart + layout.zRailLength + frame.casting.zStripBearingExtension,
        "Continuous strip spans lower anchor through upper anchor");
      for (end in ["Lower", "Upper"]) {
        final seat = insertState.worldConnector('column/$id', 'bearing${end}Face');
        near(seat.y, layout.columnFront, "Bearing mounting face preserved");
        near(seat.z,
          layout.columnMountPlane + (end == "Lower" ? 10 : layout.zRailStart + layout.zRailLength + 10),
          "Bearing anchor height preserved");
      }
    }
    check(frame.components().count(m -> m.id.startsWith("levelingFoot")) == 4,
      "four leveling feet installed");
    final frameCache = PosedParts();
    defer frameCache.close();
    for (side in ["Left", "Right"]) {
      for (end in ["Front", "Rear"]) {
        final id = side + end;
        final steelComp = frame.base.components().filter(m -> m.id == 'foot$id')[0].component;
        final footComp = frame.components().filter(m -> m.id == 'levelingFoot$id')[0].component;
        final steel = frameCache.posed(steelComp, requirePose(poses, 'base/foot$id'));
        final foot = frameCache.posed(footComp, requirePose(poses, 'levelingFoot$id'));
        final nutComp = frame.components().filter(member -> member.id == 'footSupportNut$id')[0].component;
        final nutPose = requirePose(poses, 'footSupportNut$id');
        final nut = frameCache.posed(nutComp, nutPose);
        near(steel.distance(nut), 0, "support nut bears on the plate underside");
        final pressed = frameCache.posed(nutComp, F.compose(F.translation(0, 0, 1e-3), nutPose));
        var bearing = steel.intersect(pressed);
        check(bearing.volume() > 1e-6, "upward foot reaction meets the steel plate");
        bearing.close();
        pressed.close();
        final lowered = frameCache.posed(nutComp, F.compose(F.translation(0, 0, -1e-3), nutPose));
        bearing = steel.intersect(lowered);
        near(bearing.volume(), 0, "support separates when the foot reaction reverses");
        bearing.close();
        lowered.close();
        var common = steel.intersect(foot);
        near(common.volume(), 0, "stem clears bored steel seat");
        common.close();
        final body = frameCache.posed(frame.base.body, requirePose(poses, "base/casting"));
        common = body.intersect(foot);
        near(common.volume(), 0, "foot clears access pocket and stem opening");
        common.close();
        near(body.distance(steel), 0, "bearing plate contacts the casting ceiling");
        final plateUp = frameCache.posed(steelComp,
          F.compose(F.translation(0, 0, 1e-3), requirePose(poses, 'base/foot$id')));
        final ceilingContact = body.intersect(plateUp);
        check(ceilingContact.volume() > 1e-6, "upward plate reaction meets the casting ceiling");
        ceilingContact.close();
        plateUp.close();
        check(frame.casting.footPlateSide * Math.sqrt(2) < frame.casting.footAccessDepth,
          "floating bearing plate stays in the pocket at every rotation around the rod");
        common = body.intersect(nut);
        near(common.volume(), 0, "support nut clears the dry access pocket");
        common.close();
        body.close();
        steel.close();
        foot.close();
        nut.close();
      }
    }
    check(layout.columnFootWidth > layout.columnWidth, "column has a wider separate foot");
    for (side in ["Left", "Right"]) {
      for (end in ["Front", "Rear"]) {
        final id = side + end;
        final bolt = requirePose(poses, 'columnBolt$id');
        final casting = frameCache.posed(frame.column.body, requirePose(poses, "column/casting"));
        final sign = bolt.x < 0 ? -1 : 1;
        final bit = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(6, bolt.z + 6,
          layout.columnMountPlane + 68, bolt.x, bolt.y));
        final handle =
          materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(bolt.x,
          bolt.y, layout.columnMountPlane + 68), materia.cad.modeling.Vector(sign, 0, 0), 6, 0,
          layout.columnFootWidth / 2 - Math.abs(bolt.x) + 60));
        for (access in [bit, handle]) {
          final common = casting.intersect(access);
          near(common.volume(), 0, "column bolt has side-entry L-key access");
          common.close();
          access.close();
        }
        final blocked = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(6, bolt.z + 12,
          layout.columnMountPlane + 180, bolt.x, bolt.y));
        final common = casting.intersect(blocked);
        check(common.volume() > 1, "column taper stays closed above the bolt");
        common.close();
        blocked.close();
        casting.close();
        near(bolt.z, layout.columnMountPlane + layout.insertThickness, "clamp head bears on steel sole");
        final screw = cast(frame.components().filter(m -> m.id
          == 'columnBolt$id')[0].component, materia.machine.standard.SocketHeadCapScrew);
        final tip:Float = bolt.z - screw.shankLength();
        final anchor = requirePose(poses, 'base/column$id');
        check(tip < layout.railPlane && tip > anchor.z, "actual clamp screw engages the declared embedded anchor");
      }
    }
    final restored:MachineAssembly = MachineAssembly.decode(frame.encode(),
      materia.machine.milling.MillingComponents.registry());
    restored.validate();
    check(restored.components().length == frame.components().length, "frame recipe roundtrip preserves parts");
    final restoredPoses:Map<String, AssemblyFrame> = restored.solvedPoses();
    final originalColumn = frame.column.body.geometry();
    final rebuiltColumn = restored.components().filter(m -> m.id == "column/casting")[0].component.geometry();
    near(originalColumn.volume(), rebuiltColumn.volume(), "tapered foot and access wells survive recipe roundtrip");
    originalColumn.close();
    rebuiltColumn.close();
    for (member in frame.components()) {
      final original = requirePose(poses, member.id);
      final rebuilt = requirePose(restoredPoses, member.id);
      near(rebuilt.x, original.x, "roundtrip X");
      near(rebuilt.y, original.y, "roundtrip Y");
      near(rebuilt.z, original.z, "roundtrip Z");
    }
    final study = MillFramePreview.concept(reference, frame);
    study.validate();
    check(study.checkGroups().items.length == 0, "framed concept fully grouped");
    final ownership = study.functionalGroups();
    var grouped = 0;
    for (_ in ownership.keys()) grouped++;
    check(grouped == study.components().length, "framed concept ownership is total and single-valued");
    check(ownership.get("zAxis/railLeft") == "Z axis/zAxis/Z axis", "Z fixed rail shares the axis function");
    for (id => value in ownership) {
      if (id.startsWith("rail-bolt-railZ"))
        check(value == ownership.get("zAxis/railLeft"), "Z rail bolt shares its fixed guide function");
    }
    final selections = study.sets();
    final moves = selections.filter(s -> s.id == "moves:xyStage/x")[0].members;
    check(moves.contains("xyStage/table") && !moves.contains("xyStage/railXFront"),
      "mill moves-with X follows the table, not fixed guides");
    check(selections.filter(s -> s.id == "kind:Fasteners")[0].members.length > 0,
      "mill fastener set derives from metadata");
    println("Bench mill groups: " + grouped + " concept members, no ungrouped members; " + selections.length
      + " derived sets");
    final studyPoses:Map<String, AssemblyFrame> = study.solvedPoses();
    reference.solvedPoses();
    check(!study.components().any(m -> m.id == "reference/base" || m.id == "reference/column"),
      "old structural bodies omitted");
    for (id in ["railYLeft", "saddle", "table", "screwX", "screwY"]) {
      check(studyPoses.exists('xyStage/$id'),
        'mechanical XY part $id included');
    }
    final table = requirePose(studyPoses, "xyStage/table");
    near(table.z, xy.tableBottom, "table follows new stack datum");
    near(table.y, z.spindleY, "table centred beneath spindle");
    final interfaces:MillFrameInterfaces = {
      yRailSpacing: layout.yRailSpacing,
      yRailStart: layout.yRailStart,
      yRailLength: layout.yRailLength,
      columnFront: layout.columnFront,
      columnHeight: layout.columnHeight,
      zRailSpacing: layout.zRailSpacing,
      zRailStart: layout.zRailStart,
      zRailLength: layout.zRailLength
    };
    final variant = BenchMillFrame.create(MillFrameLayout(interfaces,
      {baseWidth: 620, baseHeight: 260, columnWidth: 360, columnDepth: 300}));
    variant.validate();
    final variantPoses:Map<String, AssemblyFrame> = variant.solvedPoses();
    final variantColumn = requirePose(variantPoses, "column/casting");
    near(variantColumn.z, 260, "changed base height moves the column interface");
    near(variantColumn.y - 150, layout.columnFront, "deeper column preserves the guide datum");
    for (foundation in [variant.base, variant.column]) {
      final shape = foundation.body.geometry();
      check(shape.valid() && shape.solidCount() == 1, "resized frame stays connected");
      shape.close();
    }
    rejects(() -> MillFrameLayout(interfaces, {baseWidth: 100}), "reject unsupported guide/column layout");
    rejects(() -> MillFrameLayout(interfaces, {columnJointGapMm: 20}), "reject excessive column joint gap");
    rejects(() -> MillFrameLayout(interfaces, {wall: Math.NaN}), "reject nonfinite geometry");
    rejects(() -> MillFrameLayout(interfaces, {roof: 220}), "reject absent underside cavities");
    rejects(() -> MillFrameLayout(interfaces, {columnDepth: 120}), "reject overlapping column sole pads");
    println('Mill frame: $assertions assertions passed');
  }
}

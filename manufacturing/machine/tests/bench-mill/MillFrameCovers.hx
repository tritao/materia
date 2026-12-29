import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.BoltedFace;
import materia.machine.component.MachineComponent;
import materia.machine.enclosure.cover.WayCover;
import materia.machine.enclosure.cover.WayCoverCatalog;
import materia.machine.enclosure.cover.WayCoverMount;
import materia.machine.enclosure.cover.WayCoverMount.MountAttachment;
import materia.machine.enclosure.cover.WayCoverMount.MountStock;
import materia.machine.enclosure.cover.WayCoverPlan;
import materia.machine.milling.MillCoverOutrigger;
import materia.machine.milling.MillXYStage;
import std.collections.ReadonlyArray;

/** Authored Small mill protection. Mounts refer to independently defined steel/casting datums. */
class MillFrameCovers {
  public static inline final WALL_X:Float = 400;

  static function stock(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):MountStock return {
    x0: x0,
    x1: x1,
    y0: y0,
    y1: y1,
    z0: z0,
    z1: z1
  };
  static function face(origin:{x:Float, y:Float, z:Float}, normal:{x:Float, y:Float, z:Float},
      axis:{x:Float, y:Float, z:Float}):AssemblyFrame return BoltedFace.frameOf(origin, normal, axis);

  /** Fresh parts: assembling a concept never drills a caller's reusable stage. */
  public static function stage(xy:MillXYStage):MachineAssembly {
    final l = xy.layout;
    final result = xy.snapshot();
    final placer = MillFrameCoverPlacer(result);
    result.group("X axis/Protection");
    for (side in [-1, 1]) {
      final id = side < 0 ? "coverXLeft" : "coverXRight";
      final wallId = id + "Wall";
      final xShape = WayCoverPlan.boxCover(80, 116, 97, true);
      final plan = WayCoverPlan(WayCoverCatalog.get(BenchMill.COVER_ROW),
        183,
        67,
        2 * l.xHalfTravel,
        WALL_X - 200 - l.xHalfTravel,
        xShape);
      final tabs:MountAttachment = {
        stock: [for (s in [-1, 1]) stock(s < 0 ? -88 : 74, s < 0 ? -74 : 88, -16, 0, -20, 0)],
        bolted: [for (s in [-1, 1]) BoltedFace.clamped('mount$s',
          face({x: s * 74, y: -8, z: -10}, {x: s, y: 0, z: 0}, {x: 0, y: 0, z: 1}),
          [{x: 0, y: 0}],
          5.5,
          14, {size: "M5", drawn: false})],
        pinned: []
      };
      for (ySide in [-1, 1]) {
        placer.attach('$id-beam$ySide',
          MillCoverOutrigger(side, ySide),
          F.translation(side * 225, l.centreY + ySide * 62, l.saddleBottom),
          "saddle");
      }
      placer.attach(wallId,
        WayCoverMount('MILL-FRAME-X-WALL$side',
        plan.fullPlateHalf() + 4, plan.plateHigh() + 4, 14, {attachment: tabs}),
        AxisBuilder.orient(side * WALL_X, l.centreY, l.xRailPlane, [0, 0, 1], [-side, 0, 0]),
        "saddle");
      final cover = WayCover.installOn(result,
        placer,
        {
          id: id,
          row: BenchMill.COVER_ROW,
          fixedParent: wallId,
          movingParent: "table",
          leader: {id: "x", lower: -l.xHalfTravel, upper: l.xHalfTravel, initial: 0},
          origin: [side * WALL_X, l.centreY, l.xRailPlane],
          along: [-side, 0, 0],
          up: [0, 0, 1],
          width: 183,
          height: 67,
          space: plan.space,
          shape: xShape
        });
      if (side < 0) {
        result.addServicePrerequisites("xScrewWithdrawal", cover.members().concat([wallId]));
        result.addServicePrerequisites("xMotorWithdrawal", cover.members().concat([wallId]));
      }
    }
    return result;
  }

  public static function finish(result:MachineAssembly):Void {
    final clamped = [for (entry in result.components()) if (entry.id.startsWith("xyStage/cover")) entry.id];
    result.deriveFasteners({clampedMembers: clamped});
    var wipers = 0;
    for (entry in result.components()) {
      if ((entry.component is materia.machine.motion.LinearRailBlock)) wipers += 2;
    }
    result.addBomItem(materia.machine.enclosure.cover.WayWiperCatalog.bomItem("WIPER-HG15-SCRAPER", wipers));
  }
}

private class MillFrameCoverPlacer implements materia.machine.enclosure.cover.WayCover.CoverMembers {
  final poses:Map<String, AssemblyFrame>;
  public function new(final mill:MachineAssembly) {
    poses = mill.solvedPoses();
  }
  public function axisDirection(id:String):ReadonlyArray<Float> return switch (id) {
    case "x":
      [-1, 0, 0];
    case "y":
      [0, -1, 0];
    case _:
      throw id;
  };
  public function attach(id:String, c:MachineComponent, p:AssemblyFrame, parent:String):Void {
    hang(id, c, p, parent);
    mill.addMate(id + "-mount", "fixed", parent, "to-" + id, id, "attach-" + id);
  }
  public function hang(id:String, c:MachineComponent, p:AssemblyFrame, parent:String):Void {
    mill.addComponent(id, c);
    poses.set(id, p);
    final at = F.translation(p.x, p.y, p.z);
    final parentPose = poses.get(parent);
    if (parentPose == null) throw 'Cover "$id" hangs from "$parent", which has no pose';
    mill.addMemberConnector(parent, "to-" + id, F.compose(F.inverse(parentPose), at));
    mill.addMemberConnector(id, "attach-" + id, F.compose(F.inverse(p), at));
  }
}

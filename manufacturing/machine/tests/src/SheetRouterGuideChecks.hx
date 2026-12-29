import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LinearRail;
import materia.machine.motion.transmission.HelicalPinion;

/** Mechanical guide alignment, moving-rail reach and revised drive sizing. */
class SheetRouterGuideChecks {
  static function check(ok:Bool, label:String):Void {
    if (!ok) throw "SR6: " + label;
  }
  public static function main():Void {
    final alternative = HelicalPinion(ComponentValues().setNumber("normalModule", 2).setInteger("teeth", 15));
    check(Math.abs(Math.PI * alternative.pitchDiameter() - 100) < 1e-7,
      "module 2 / 15 teeth preserves 100 mm/rev without undercut");
    for (length in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(length));
      final state = AssemblyState(machine.definition());
      check(machine.routerSpec.gantry().beamFootWelded, "welded beam feet selected");
      final zPlate = cast(machine.component("zCarriage"), materia.machine.gantry.GantryParts.GantryStiffenedPlate);
      final solid = zPlate.geometry();
      final expected = zPlate.width * zPlate.depth * zPlate.height + 2 * zPlate.depth * (zPlate.ribWidth
        * zPlate.ribDepth - (zPlate.ribWidth - 2 * zPlate.ribWall) * (zPlate.ribDepth - 2 * zPlate.ribWall));
      check(solid.valid() && Math.abs(solid.volume() / expected - 1) < 1e-7,
        "closed Z side sections have valid geometry and volume");
      solid.close();
      var braces = 0;
      for (member in machine.base.frame.analysisMembers()) {
        if (member.name.contains("Brace")) braces++;
      }
      check(braces == 16, "sixteen frame braces selected");
      final fixed = state.worldPose("blockZ");
      final rail = state.worldPose("railZ");
      state.setJoint("z", machine.routerSpec.travelZ);
      state.forwardKinematics();
      check(Math.abs(state.worldPose("blockZ").z - fixed.z) < 1e-6, "Z blocks remain on X carriage");
      check(Math.abs(state.worldPose("railZ").z - rail.z + machine.routerSpec.travelZ) < 1e-6,
        "Z rails move with plate");
      check(Math.abs(machine.zeroPose("foot03").y - 1575) < 1e-6
        && Math.abs(machine.zeroPose("foot13").y - 1575) < 1e-6,
        "additional anchored leg pair at Y1575");
      final cache = materia.machine.assembly.PosedParts();
      defer cache.close();
      final posedRam = cache.posed(zPlate, state.worldPose("zCarriage"));
      final gap = posedRam.shape.bounds().get_min().get_z() - machine.boardTop;
      posedRam.close();
      final tip = state.worldConnector("longestTool", "tip");
      final beam = state.worldPose("beam");
      check(Math.abs(gap - 149) < 1e-6, "149 mm ram clearance retained after datum recovery");
      check(Math.abs(beam.z - tip.z - 367.75) < 1e-6, "60 mm spindle drop recovered: 367.75 mm beam-to-tip lever");
      final entryY = machine.zeroPose("frameFront").y - 200;
      final exitY = machine.workOrigin.y;
      final loading =
        materia.machine.component.PartRecordings.evaluate(b -> b.translate(b.block(machine.routerSpec.workX,
        exitY - entryY, machine.routerSpec.sheetThickness),
        machine.routerSpec.workX / 2,
        (entryY + exitY) / 2,
        machine.boardTop));
      for (id in ["base", "frameFront", "frameLeft", "frameRight", "railPadYLeft", "railPadYRight"]) {
        final placed = cache.posed(machine.component(id), machine.zeroPose(id));
        final common = placed.intersect(loading);
        final volume = common.volume();
        common.close();
        placed.close();
        check(volume < 0.05, "full-width 40 mm sheet front-loading clearance: " + id + " / " + volume + " mm3");
      }
      loading.close();
      println("SR6 Y=" + length
        + " ram clearance=" + gap + " mm; beam-to-tip=" + (beam.z - tip.z) + " mm; front-loading sweep passed");
      for (x in [0.0, 800.0, 1600.0]) {
        for (q in [0.0, machine.routerSpec.travelZ / 2, machine.routerSpec.travelZ]) {
          state.setJoint("x", x);
          state.setJoint("z", q);
          state.forwardKinematics();
          for (id in ["blockZ", "blockZ01", "blockZ10", "blockZ11"]) {
            final railId = id == "blockZ" || id == "blockZ01" ? "railZ" : "railZRight";
            final railPart = cast(machine.component(railId), LinearRail);
            final at = F.compose(F.inverse(state.worldPose(railId)), state.worldConnector(id, "rail"));
            check(Math.abs(at.x) + Math.abs(at.y) < 1e-6, "fixed Z block remains aligned with moving rail");
            final reach = railPart.spec.railEndMargin + railPart.spec.blockLength / 2;
            check(at.z >= reach - 1e-6 && at.z <= railPart.length - reach + 1e-6,
              "moving Z rail covers each block throughout stroke");
          }
        }
      }
      machine.check().throwIfErrors();
      for (axis in ["x", "y", "z"]) {
        final row = SheetRouterSizing.report(machine, axis);
        check(row.failures.length == 0, axis + " selected drive passes: " + row.failures.join(","));
        println("SR6 Y=" + length + " " + axis + " mass=" + row.movingMassKg + " RMS=" + row.demand.rmsNm);
      }
    }
    println("SR6 guide layout, moving-rail travel and selected drive checks passed");
  }
}

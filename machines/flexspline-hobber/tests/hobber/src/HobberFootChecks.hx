import hobber.HobberComponents;
import hobber.HobberSkeleton;
import hobber.MineralCastBed;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.structural.LevelingFoot;
/** Verify the load-bearing roof, wrench access and plate extraction using exact solids. */
class HobberFootChecks {
  public static function run():Void {
    var n = 0;
    function check(ok:Bool, label:String):Void {
      n++;
      if (!ok) throw label;
    }
    final machine = FlexsplineHobber();
    final members = machine.components();
    final feet = HobberSkeleton.reference().feet();
    check(feet.length == 3, "three primary support points");
    check(!machine.bed.insertLocations().any(p -> p.id.startsWith("foot")),
      "no permanently embedded foot anchors");
    final features = machine.bed.body.castingFeatures();
    check(!features.any(feature -> feature.id.contains("plate-register")
      || feature.id.contains("stem-upper")),
      "no cast plate registers or upper stud passages");
    final restored = MachineAssembly.decode(machine.encode(), HobberComponents.registry());
    check(restored.components().length == members.length, "separate foot hardware persists");
    final body = machine.bed.body.geometry();
    final plate = LevelingFoot.of(Plate(MineralCastBed.FOOT_PLATE_WIDTH,
      MineralCastBed.FOOT_PLATE_WIDTH,
      MineralCastBed.FOOT_PLATE_THICKNESS,
      26));
    final cache = PosedParts();
    final began = std.time.Clock.unixTime();
    final poses = machine.solvedPoses();
    final castingPose = poses.get("bed/casting");
    if (castingPose == null) throw "Missing bed/casting pose";
    final toCasting = F.inverse(castingPose);
    function volumeInBody(shape:Part):Float {
      final common = shape.intersect(body);
      final v = common.volume();
      common.close();
      return v;
    }
    function box(w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Part
      return materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(x - w / 2, x + w / 2, y - d / 2,
        y + d / 2,
        z, z + h));
    {
      defer {
        body.close();
        cache.close();
      }
      for (i in 0...feet.length) {
        final p = feet[i];
        final roof = box(MineralCastBed.FOOT_PLATE_WIDTH,
          MineralCastBed.FOOT_PLATE_WIDTH,
          MineralCastBed.FOOT_SUPPORT_TOP - MineralCastBed.FOOT_ROOF,
          p.x,
          p.y,
          MineralCastBed.FOOT_ROOF);
        final expected = roof.volume();
        check(Math.abs(volumeInBody(roof) - expected) < 1e-5, "continuous solid compression roof " + i);
        roof.close();
        final passage = box(MineralCastBed.FOOT_STEM_CLEARANCE, MineralCastBed.FOOT_STEM_CLEARANCE,
          MineralCastBed.FOOT_FLOOR, p.x, p.y, 0);
        check(volumeInBody(passage) < 0.001, "lower stud has casting clearance " + i);
        passage.close();
        final foot = members.filter(member -> member.id == "foot" + i)[0];
        final footPose = poses.get(foot.id);
        if (footPose == null) throw "Missing foot pose " + foot.id;
        final installedFoot = cache.posed(foot.component, F.compose(toCasting, footPose));
        final overlap = volumeInBody(installedFoot);
        installedFoot.close();
        check(overlap < 0.001, "actual installed foot ends below the solid compression roof " + i);
        // An 80 mm-wide, 12 mm-thick wrench corridor reaches both nuts.
        for (z in [
          MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 9.5,
          MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 28.5
        ]) {
          final alongX = i == 2;
          final edge = if (alongX) machine.bed.body.parameterNumber("width") / 2 + 40 else if (p.y < 0)
            -440.0 else 440.0;
          final start = alongX ? p.x : p.y;
          final low = Math.min(start - 40, edge);
          final high = Math.max(start + 40, edge);
          final wrench = box(alongX ? high - low : 80,
            alongX ? 80 : high - low,
            12,
            alongX ? (low + high) / 2 : p.x,
            alongX ? p.y : (low + high) / 2,
            z - 6);
          check(volumeInBody(wrench) < 0.001, "side wrench corridor clear " + i);
          wrench.close();
        }
        // Once unloaded, nuts lowered and stem withdrawn, lower the plate then slide out.
        // Both motions are checked; removal is not possible under machine weight.
        for (j in 0...11) {
          final placed = cache.posed(plate,
            F.translation(p.x, p.y, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 2 * j));
          check(volumeInBody(placed) < 0.001, "plate lowering clear " + i + ":" + j);
          placed.close();
        }
        for (j in 0...16) {
          final dx = i == 2 ? 15.0 * j : 0.0;
          final dy = if (i == 2) 0.0 else if (i == 0) -15.0 * j else 15.0 * j;
          final placed = cache.posed(plate,
            F.translation(p.x + dx, p.y + dy, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 20));
          check(volumeInBody(placed) < 0.001, "plate side extraction clear " + i + ":" + j);
          placed.close();
        }
        final loaded = cache.posed(plate,
          F.translation(p.x, p.y, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS));
        check(volumeInBody(loaded) < 0.001, "installed plate bears directly on the solid roof " + i);
        loaded.close();
        check(members.count(m -> m.id == "footSeat" + i
          || m.id == "footNut" + i || m.id == "footLocknut" + i || m.id == "foot" + i) == 4,
          "four separate physical components per foot");
      }
    }
    final base = FlexsplineHobberBaseReport.measure(machine);
    final reaction = base.feet.worstReactionN;
    check(Math.isFinite(reaction) && reaction > 0, "worst foot reaction is finite and positive");
    final samples = base.beam.samples;
    check(samples.length == 21, "gravity study covers the full declared X positions");
    for (sample in samples) {
      var sum = 0.0;
      for (force in sample.footReactionN) {
        check(Math.isFinite(force) && force > 0, "each primary foot carries a positive finite load");
        sum += force;
      }
      check(Math.abs(sum - base.machineKg * 9.80665) < base.machineKg * 9.80665 * 1e-9,
        "foot reactions balance total machine weight");
    }
    check(base.beam.status == "unsupported" && base.beam.newMinimumIyMm4 == null && base.beam.passed == false,
      "round socket sections do not become a passing beam screen");
    final contactArea = MineralCastBed.FOOT_PLATE_WIDTH * MineralCastBed.FOOT_PLATE_WIDTH - 26 * 26 * Math.PI / 4;
    final result = {
      assertions: n,
      seconds: std.time.Clock.unixTime() - began,
      footCount: 3,
      pocketRoofMm: MineralCastBed.FOOT_ROOF,
      pocketFloorMm: MineralCastBed.FOOT_FLOOR,
      roofThicknessMm: MineralCastBed.FOOT_SUPPORT_TOP - MineralCastBed.FOOT_ROOF,
      plateMm: [110, 110, 15],
      stemClearanceMm: 28,
      thread: "M24x3 nominal, semantic threads",
      worstFootReactionN: reaction,
      meanRoofBearingStressMPa: reaction / contactArea,
      basis: "Static gravity reaction at 21 X positions; nominal full plate contact assumed. Bearing stress is a preliminary average, not a roof bending, creep, fatigue, thread or dynamic stability qualification.",
      replacement: "Unload and lift base before withdrawing foot stem, lowering plate and extracting through side opening; never remove a loaded support.",
      base: base
    };
    final output = std.process.Environment.variable("HOBBER_FOOT_EVIDENCE");
    if (output != null) std.fs.Files.writeText(output, materia.project.CanonicalJson.write(result)).unwrap();
    println("HOBBER_FOOT_PASS " + materia.project.CanonicalJson.write(result));
  }
}

import hobber.*;
import hobber.HobberSkeleton;
import hobber.MineralCastBed;
import machinekit.structural.LevelingFoot;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
/** Verify the load-bearing roof, wrench access and plate extraction using exact solids. */
class HobberFootChecks {
  public static function run():Void {
    var n = 0;
    function check(ok:Bool, label:String):Void {
      n++;
      if (!ok) throw label;
    }
    var machine = new FlexsplineHobber(), members = machine.components(), feet = HobberSkeleton.reference().feet();
    check(feet.length == 3, "three primary support points");
    check(machine.bed.insertLocations().filter(p -> p.id.startsWith("foot")).length == 0,
      "no permanently embedded foot anchors");
    var features = machine.bed.body.castingFeatures();
    check(features.filter(feature -> feature.id.indexOf("plate-register") >= 0
      || feature.id.indexOf("stem-upper") >= 0).length == 0,
      "no cast plate registers or upper stud passages");
    var restored = MachineAssembly.decode(machine.encode(), HobberComponents.registry());
    check(restored.components().length == members.length, "separate foot hardware persists");
    var body = machine.bed.body.geometry(),
      plate = LevelingFoot.of(Plate(MineralCastBed.FOOT_PLATE_WIDTH,
        MineralCastBed.FOOT_PLATE_WIDTH,
        MineralCastBed.FOOT_PLATE_THICKNESS,
        26)),
      cache = new PosedParts();
    var plateShape = plate.geometry(), began = std.time.Clock.unixTime();
    var poses = machine.solvedPoses(), castingPose = poses.get("bed/casting");
    if (castingPose == null) throw "Missing bed/casting pose";
    var toCasting = F.inverse(castingPose);
    function volumeInBody(shape:Part):Float {
      var common = shape.intersect(body);
      var v = common.volume();
      common.close();
      return v;
    }
    function box(w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Part {
      var raw = Part.box(w, d, h), p = raw.translated(new Vector(x, y, z));
      raw.close();
      return p;
    }
    {
      defer {
        plateShape.close();
        body.close();
        cache.close();
      }
      for (i in 0...feet.length) {
        var p = feet[i];
        var roof = box(MineralCastBed.FOOT_PLATE_WIDTH,
          MineralCastBed.FOOT_PLATE_WIDTH,
          MineralCastBed.FOOT_SUPPORT_TOP - MineralCastBed.FOOT_ROOF,
          p.x,
          p.y,
          MineralCastBed.FOOT_ROOF);
        var expected = roof.volume();
        check(Math.abs(volumeInBody(roof) - expected) < 1e-5, "continuous solid compression roof " + i);
        roof.close();
        var passage = box(MineralCastBed.FOOT_STEM_CLEARANCE, MineralCastBed.FOOT_STEM_CLEARANCE,
          MineralCastBed.FOOT_FLOOR, p.x, p.y, 0);
        check(volumeInBody(passage) < 0.001, "lower stud has casting clearance " + i);
        passage.close();
        var foot = members.filter(member -> member.id == "foot" + i)[0];
        var footPose = poses.get(foot.id);
        if (footPose == null) throw "Missing foot pose " + foot.id;
        var installedFoot = cache.posed(foot.component, F.compose(toCasting, footPose));
        var overlap = volumeInBody(installedFoot);
        installedFoot.close();
        check(overlap < 0.001, "actual installed foot ends below the solid compression roof " + i);
        // An 80 mm-wide, 12 mm-thick wrench corridor reaches both nuts.
        for (z in [
          MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 9.5,
          MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 28.5
        ]) {
          var alongX = i == 2,
            edge = alongX ? machine.bed.body.parameterNumber("width") / 2 + 40 : (p.y < 0 ? -440.0 : 440.0);
          var start = alongX ? p.x : p.y, low = Math.min(start - 40, edge), high = Math.max(start + 40, edge);
          var wrench = box(alongX ? high - low : 80,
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
          var placed = PosedParts.moved(plateShape,
            F.translation(p.x, p.y, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 2 * j));
          check(volumeInBody(placed) < 0.001, "plate lowering clear " + i + ":" + j);
          placed.close();
        }
        for (j in 0...16) {
          var dx = i == 2 ? 15.0 * j : 0.0, dy = i == 2 ? 0.0 : (i == 0 ? -15.0 * j : 15.0 * j);
          var placed = PosedParts.moved(plateShape,
            F.translation(p.x + dx, p.y + dy, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 20));
          check(volumeInBody(placed) < 0.001, "plate side extraction clear " + i + ":" + j);
          placed.close();
        }
        var loaded = PosedParts.moved(plateShape,
          F.translation(p.x, p.y, MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS));
        check(volumeInBody(loaded) < 0.001, "installed plate bears directly on the solid roof " + i);
        loaded.close();
        check(members.filter(m -> m.id == "footSeat" + i
          || m.id == "footNut" + i || m.id == "footLocknut" + i || m.id == "foot" + i).length == 4,
          "four separate physical components per foot");
      }
    }
    var base = FlexsplineHobberBaseReport.measure(machine);
    check(base.feet != null && base.feet.worstReactionN != null,
      "gravity reactions are reported independently of beam support");
    var reaction:Float = base.feet.worstReactionN;
    check(Math.isFinite(reaction) && reaction > 0, "worst foot reaction is finite and positive");
    var samples:Null<Array<Dynamic>> = base.beam.samples;
    if (samples == null) throw "Missing beam samples";
    check(samples.length == 21, "gravity study covers the full declared X positions");
    for (sample in samples) {
      var forces:Null<Array<Float>> = sample.footReactionN, sum = 0.0;
      if (forces == null) throw "Missing foot reactions";
      for (force in forces) {
        check(Math.isFinite(force) && force > 0, "each primary foot carries a positive finite load");
        sum += force;
      }
      check(Math.abs(sum - base.machineKg * 9.80665) < base.machineKg * 9.80665 * 1e-9,
        "foot reactions balance total machine weight");
    }
    check(base.beam.status == "unsupported" && base.beam.newMinimumIyMm4 == null && base.beam.passed == false,
      "round socket sections do not become a passing beam screen");
    var contactArea = MineralCastBed.FOOT_PLATE_WIDTH * MineralCastBed.FOOT_PLATE_WIDTH - 26 * 26 * Math.PI / 4;
    var result = {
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
    var output = std.process.Environment.variable("HOBBER_FOOT_EVIDENCE");
    if (output != null) std.fs.Files.writeText(output, materia.project.CanonicalJson.write(result)).unwrap();
    println("HOBBER_FOOT_PASS " + materia.project.CanonicalJson.write(result));
  }
}

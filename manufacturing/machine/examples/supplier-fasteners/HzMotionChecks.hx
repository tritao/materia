import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.catalog.HzMotionCatalog;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.PartRecordings;
import materia.machine.motion.HzMotionParts;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.MotorAdapterPlate;
import materia.machine.motion.MotorMount;
import materia.machine.motion.ScrewSupportUnit;

class HzMotionChecks {
  static function check(ok:Bool, label:String):Void {
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void {
    check(Math.isFinite(a) && Math.abs(a - b) < 1e-5, '$label: $a != $b');
  }
  static function overlap(a:Part, b:Part):Float {
    final common = a.intersect(b);
    defer common.close();
    final volume = common.volume();
    return volume;
  }
  public static function main():Void {
    final registry = MachineKitComponents.standard();
    final rows:Array<HzMotionAxis.HzMotionCatalogNote> = [];
    check(registry.has(MotorMount.recipeType().id)
      && registry.has(ScrewSupportUnit.recipeType().id) && registry.has(MotorAdapterPlate.recipeType().id),
      "HZMotion's product kinds are in the standard registry");
    check(HzMotionCatalog.coverage().length == 135, "Full six-family coverage index retained");
    for (model in HzMotionCatalog.models()) {
      final kind = HzMotionCatalog.get(model).kind;
      final component = HzMotionParts.of(model);
      println('Checking $model ($kind)');
      final p = component.geometry();
      check(p.valid(), 'Valid drawing solid: $model');
      check(p.solidCount() == 1, 'One connected purchased component: $model');
      if (kind == "mount") {
        final mount = cast(component, MotorMount);
        final s = mount.spec;
        final depth = s.pilotDepth == null ? 3.0 : Math.min(3, s.pilotDepth);
        final probe = PartRecordings.evaluate(b -> b.cylinderZ(s.pilot / 2 - 0.1, 0.1, depth - 0.1, 0, s.shaftHeight));
        near(overlap(p, probe), 0, 'Pilot passage $model');
        probe.close();
        for (hole in s.baseHoles) {
          final id = 'baseBolt${s.baseHoles.indexOf(hole)+1}';
          final datum = mount.connector(id).frame;
          near(datum.x, hole.x, "Base hole X datum");
          near(datum.z, hole.z, "Base hole Z datum");
          final holeProbe =
            PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(hole.x, -1, hole.z),
            materia.cad.modeling.Vector.Y(), hole.diameter / 2 - 0.1, 0, s.rearHeight + 2));
          near(overlap(p, holeProbe), 0, 'Actual base bore $model/$id');
          holeProbe.close();
        }
        if (s.massKg == null) {
          var rejected = false;
          try mount.massProperties() catch (_:Exception) rejected = true;
          check(rejected, "Unknown supplier mass must not become an engineering estimate");
        } else {
          near(mount.massProperties().mass, s.massKg ?? 0, "Published purchased assembly mass");
        }
      } else if (kind == "support") {
        final support = cast(component, ScrewSupportUnit);
        // The row's interface is HZMotion's drawing: same bore, shaft height and bolt pattern.
        final drawing = HzMotionCatalog.get(model);
        near(support.boreDiameter, drawing.shaftBore, 'Journal bore $model');
        near(support.spec.shaftHeight, drawing.shaftHeight, 'Shaft height $model');
        final holes = support.footHoles();
        for (i in 0...drawing.baseHoles.length) {
          near(holes[i].x, drawing.baseHoles[i].x, 'Bolt X $model');
          near(holes[i].z, drawing.baseHoles[i].z, 'Bolt Z $model');
        }
        check(support.sourceOf("HZMotion") != null, 'HZMotion publishes $model');
      }
      p.close();
    }
    for (model in HzMotionCatalog.cadModels()) {
      if (model == "M60D-BK12-C" || model == "M80E-BK15-C") continue;
      // The STEP's housing and bearing, in the support frame; its loose ring is left to the assembly.
      final support = ScrewSupportUnit.model(model, "hzmotion");
      final s = support.spec;
      final p = support.geometry();
      // The STEP's three solids are housing, bearing and the loose ring; the unit keeps the first two.
      check(p.valid() && p.solidCount() <= 2, "Supplier bearing unit leaves its loose ring to the assembly");
      final bounds = p.shape.bounds();
      near(bounds.get_min().get_y(), -s.shaftHeight, "Supplier base plane");
      near(bounds.get_min().get_z(), -s.length / 2, "Supplier front plane");
      near(bounds.get_max().get_z(), s.length / 2, "Supplier support length");
      for (c in support.connectors()) {
        if (c.name.startsWith("mount") && c.name != "mount") {
          final probe = PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(c.frame.x,
            -s.shaftHeight - 1, c.frame.z), materia.cad.modeling.Vector.Y(), support.footHoles()[0].diameter / 2 - 0.1,
            0,
            s.height + 2));
          near(overlap(p, probe), 0, "Supplier base hole matches connector");
          probe.close();
        }
      }
      final bore = PartRecordings.evaluate(b -> b.cylinderZ(s.bore / 2 - 0.1, -3.5, 3.5));
      near(overlap(p, bore), 0, "Supplier shaft passage matches connector");
      bore.close();
      final supportType = support.componentType();
      if (supportType == null) throw "Support has no recipe type " + model;
      final rebuilt = cast(supportType.create(support.values()), ScrewSupportUnit);
      check(rebuilt.designation == support.designation && rebuilt.drawing == "hzmotion",
        "Saved recipe keeps the HZMotion drawing");
      check(ScrewSupportUnit.model(model).designation == support.designation, "Drawing leaves the part number");
      p.close();
    }
    var blocked = false;
    try MotorMount.of("M60D-EK12-C", null, "hzmotion") catch (_:Exception) blocked = true;
    check(blocked, "Discrepant mount STEP is excluded from recipes");
    final oldDrawing = MotorMount.of("M60D-BK12-C", "hzmotion-pdf-2025-04-09-v1");
    near(oldDrawing.spec.baseHoles[2].x, -25, "Saved v1 drawing retains its historical transcription");
    final oldDrawingType = oldDrawing.componentType();
    if (oldDrawingType == null) throw "Legacy drawing has no recipe type";
    check(cast(oldDrawingType.create(oldDrawing.values()),
      MotorMount).spec.revision == oldDrawing.spec.revision,
      "Legacy drawing revision still reconstructs");
    final borrowed = HzMotionCatalog.get("M60D-BK12-C").baseHoles;
    final holeCount = borrowed.length;
    borrowed.pop();
    check(holeCount > 0 && HzMotionCatalog.get("M60D-BK12-C").baseHoles.length == holeCount,
      "Catalog records cannot mutate the shared source");
    near(HzMotionCatalog.get("M60D-BK12-C").pilot, 50, "Catalog keeps the drawing's pilot diameter");
    final modular = MachineAssembly();
    modular.addComponent("bracket", MotorMount.of("M60D-FK12-A"));
    modular.addComponent("bearing", ScrewSupportUnit.model("FK12"));
    modular.addMate("bearing-seat", "fixed", "bracket", "fixedSupport", "bearing", "flangeFront");
    modular.validate();
    final solved:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = modular.solvedPoses();
    final cache = PosedParts();
    final members = modular.components();
    final bracketPose = solved.get("bracket");
    final bearingPose = solved.get("bearing");
    if (bracketPose == null || bearingPose == null) throw "Missing modular FK12 pose";
    near(cache.overlap(members.filter(m -> m.id == "bracket")[0].component,
      bracketPose,
      members.filter(m -> m.id == "bearing")[0].component,
      bearingPose),
      0,
      "Modular FK12 pilot fits bracket rear seat");
    cache.close();
    final kk = MachineAssembly();
    kk.addComponent("body", MotorMount.of("KK86-FK10L"));
    kk.addComponent("adapter", MotorAdapterPlate("KK86-80EP-adapter"));
    kk.addMate("adapter-seat", "fixed", "body", "motor", "adapter", "body");
    kk.validate();
    final kkPoses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = kk.solvedPoses();
    final kkCache = PosedParts();
    final kkMembers = kk.components();
    final bodyPose = kkPoses.get("body");
    final adapterPose = kkPoses.get("adapter");
    if (bodyPose == null || adapterPose == null) throw "Missing KK adapter pose";
    near(kkCache.overlap(kkMembers.filter(m -> m.id == "body")[0].component,
      bodyPose,
      kkMembers.filter(m -> m.id == "adapter")[0].component,
      adapterPose),
      0,
      "KK adapter locating spigot seats without interference");
    kkCache.close();
    final zFindings =
      MotorAdapterPlate("KK86-80EP-adapter").findings(LeadshineServo.model("ELM2H-0750LA80E").mounting());
    check(zFindings.length == 2, "Z locating dimensions match but pilot depth and M5 joint remain unqualified");
    final motor = LeadshineServo.model("ELM2H-0400LA60F");
    final findings = MotorMount.of("M60D-BK12-C").findings(motor.mounting());
    check(findings.length == 1 && findings[0].contains("thread depth"),
      "400 W nominal mounting dimensions match; thread depth remains unknown");
    check(MotorMount.of("M80E-BK15-C").findings(motor.mounting()).length > 1, "Wrong frame is rejected");
    rows.push({
      model: "BF12",
      status: "Housing and bearing from the STEP; the DIN 471 ring is its own part, installed in the groove"
    });
    HzMotionAxis.checkAndWrite(rows);
    println("HZMotion catalog geometry, compatibility and drive-stack checks passed");
  }
}

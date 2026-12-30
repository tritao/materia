import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.PartRecordings;
import materia.machine.motion.DsgNutHousing;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuDrawingScrew;
import materia.machine.motion.SfuFamilyData;
import materia.machine.motion.SfuNut;
import materia.project.SceneArtifact;

class SfuFamilyChecks {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function rejects(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function bom(axis:MachineAssembly):String {
    final lines = axis.billOfMaterials().lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return materia.project.CanonicalJson.write(lines);
  }
  public static function main():Void {
    final rows:Array<std.json.JsonValue> = [];
    final assembly = MachineAssembly();
    final registry = MachineKitComponents.standard();
    rejects(() -> SfuNut("SFU2005"), "Require explicit root");
    rejects(() -> DsgNutHousing("DSG20H"), "Require explicit thread depths");
    rejects(() -> ScrewSupportUnit.model("FK17", "vallder"), "Quarantine FK17 flange discrepancy");
    rejects(() -> ScrewSupportUnit.model("FF17", "vallder"), "Quarantine FF17 flange discrepancy");
    for (model in SfuFamilyData.nutModels()) {
      final s = SfuFamilyData.nut(model);
      final root = s.diameter - 4;
      final nut = SfuNut(model, root);
      final housingModel = "DSG" + s.diameter.toInt() + "H";
      final housing = DsgNutHousing(housingModel,
        10,
        10);
      final body = nut.geometry();
      final holder = housing.geometry();
      check(body.valid() && holder.valid(), "Valid SFU/DSG " + model);
      final posed = body.placed(Location(Plane(Vector(0, housing.spec.shaftHeight, -s.offset - s.thickness),
        Vector.Y(),
        Vector.Z())));
      final common = holder.intersect(posed);
      final overlap = common.volume();
      check(overlap < 0.001, "Nut/housing seats " + model + ": " + overlap);
      common.close();
      final points = nut.boltPattern();
      final other = housing.flangePattern();
      for (i in 0...points.length) {
        check(Math.abs(-points[i].y - other[i].x) + Math.abs(points[i].x - other[i].y)
          < 1e-6,
          "Rotated SFU/DSG bolt axes " + model);
      }
      for (c in housing.connectors()) {
        if (c.name.startsWith("baseBolt")) {
          final probe = PartRecordings.evaluate(b -> b.cylinderAlong(Vector(c.frame.x, 0, c.frame.z), Vector.Y(), 1,
            0.1, 9.9));
          final hit = holder.intersect(probe);
          check(hit.volume() < 0.001, "DSG base thread direction");
          hit.close();
          probe.close();
        }
      }
      for (p in other) {
        final probe = PartRecordings.evaluate(b -> b.cylinderZ(1, 0.1, 9.9, p.x, housing.spec.shaftHeight + p.y));
        final hit = holder.intersect(probe);
        check(hit.volume() < 0.001, "DSG flange thread direction");
        hit.close();
        probe.close();
      }
      final shaft = LeadScrew(LeadScrewThread(Ball,
        s.diameter, s.pitch, 1, RightHand, root), 200);
      final shaftPart = shaft.geometry();
      final shifted = shaftPart.translated(Vector(0,
        housing.spec.shaftHeight, -50));
      final touch = holder.intersect(shifted);
      check(touch.volume() < 0.001, "Screw clears housing");
      touch.close();
      shifted.close();
      shaftPart.close();
      final offset = (s.diameter - 16) * 60 + (s.pitch == 10 ? 140 : 0);
      assembly.addComponent(model + "-housing", housing, F.translation(offset, 0, 0));
      // Assembly pose is a quarter-turn about Z and the flange seat at Z=0.
      assembly.addComponent(model + "-nut",
        nut,
        AssemblyFrame(offset, housing.spec.shaftHeight, -s.offset - s.thickness, 0, 0, Math.sqrt(0.5),
        Math.sqrt(0.5)));
      rows.push(materia.project.CanonicalJson.toJsonValue({
        model: model,
        housing: housingModel,
        overlapMm3: overlap,
        assumedRootDiameter: root,
        assumedThreadDepth: 10
      }));
      posed.close();
      body.close();
      holder.close();
    }
    for (model in SfuDrawingScrew.models()) {
      final large = model.startsWith("SFU25");
      final screw = SfuDrawingScrew(model,
        500,
        if (large) 21 else if (model.startsWith("SFU16")) 13 else 16);
      final p = screw.geometry();
      check(p.valid() && p.solidCount() == 1, "Drawing screw solid " + model);
      check(screw.axialComplianceBetween(0, 500) > 0
        && Math.abs(screw.axialStiffness() * screw.axialComplianceBetween(0,
        500) - 1) < 1e-9,
        "Piecewise shaft compliance " + model);
      final ends = SfuFamilyData.ends(model);
      check(screw.fixedEnd == ends.fixedEnd && screw.journalDiameter == ends.journalDiameter
        && screw.journalStart == ends.couplingLength + ends.threadReliefLength,
        "Drawing screw ends " + model);
      for (fixed in [true, false]) {
        final support = ScrewSupportUnit.forScrew(screw.thread.screwDiameter,
          fixed, "vallder");
        final body = support.geometry();
        final journalDiameter = fixed ? screw.journalDiameter : screw.floatingJournalDiameter;
        check(support.spec.bore == journalDiameter, "Journal/support diameter " + model);
        final journal = PartRecordings.evaluate(b -> b.cylinderZ(journalDiameter / 2 - 0.03, -0.5, 0.5));
        final common = body.intersect(journal);
        check(common.volume() < 0.001, "Journal/support centre " + model);
        common.close();
        journal.close();
        body.close();
      }
      assembly.addComponent(model + "-screw",
        screw,
        F.translation((large ? 800 : 650) + (model.contains("10") && !model.startsWith("10") ? 75 : 0), 0, 0));
      p.close();
    }
    assembly.validate();
    final encoded = assembly.encode();
    final loaded = MachineAssembly.decode(encoded, registry);
    check(loaded.components().length == assembly.components().length && bom(loaded) == bom(assembly),
      "SFU family recipes and engineering BOM survive reload");
    final output = std.process.Environment.variable("MATERIA_ROOT") + "/build/suppliers/vallder/";
    std.fs.Files.writeText(output + "sfu-family-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        checks: checks,
        models: rows,
        limits: [
          "Explicit root and blind thread depths are modelling assumptions",
          "Support centre probes do not qualify axial bearing seating/preload"
        ]
      }),
      "  ")).unwrap();
    std.fs.Files.writeText(output + "sfu-family.assembly.json", encoded).unwrap();
    std.fs.Files.write(output + "sfu-family.mtrg",
      SceneArtifact.encode(AssemblyPreview.scene(assembly, "SFU and DSG family"))).unwrap();
    trace(checks + " SFU/DSG geometry, journal, screw, pattern and persistence checks passed");
  }
}

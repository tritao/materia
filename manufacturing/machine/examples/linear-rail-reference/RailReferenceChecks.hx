import materia.assembly.AssemblyFrames;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.project.SceneArtifact;

/**
 * One rail and one carriage recipe, each drawn three ways: the HGR15/HGR25 measured sections and the HGH15CA/HGH25CA
 * supplier exteriors are checked against the pinned HIWIN CAD, and against the nominal drawings they replace.
 */
class RailReferenceChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 0.02, message + ': $a != $b');
  static function bounds(p:Part):{min:Array<Float>, max:Array<Float>, volume:Float, solids:Int} {
    final b = p.shape.bounds();
    return {
      min: [b.get_min().get_x(), b.get_min().get_y(), b.get_min().get_z()],
      max: [b.get_max().get_x(), b.get_max().get_y(), b.get_max().get_z()],
      volume: p.volume(),
      solids: p.solidCount()
    };
  }
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machine/examples/linear-rail-reference").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Repository not found";
      root = parent;
    }
    final output = root + "/manufacturing/machine/examples/linear-rail-reference/build/";
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    final cache = materia.machine.catalog.SupplierLibraries.hg();
    // Recipes and part identities need no supplier files; only a supplier drawing reads them.
    final configured = std.process.Environment.variable("MATERIA_HG_REFERENCE");
    std.process.Environment.setVariable("MATERIA_HG_REFERENCE", output + "deliberately-unavailable");
    final registry = materia.machine.component.MachineKitComponents.standard();
    final unprepared =
      registry.byId("machinekit.motion.linear-rail-block").create(ComponentValues().setToken("profile",
      "HGH25CA").setToken("geometry",
      "supplier"));
    check(unprepared != null && unprepared.designation == LinearRailBlock.metric("HGH25CA").designation,
      "Supplier drawing keeps the carriage's part number without its CAD");
    var missing = false;
    try {
      unprepared.geometry();
    } catch (_:Exception) missing = true;
    check(missing, "Supplier drawing reports missing CAD");
    // A file whose digest differs from its review is rejected.
    final tampered = output + "tampered";
    final file = materia.machine.catalog.SupplierLibraries.asset(tampered,
      materia.machine.motion.HgReferenceData.hash("HGH15CA"));
    for (dir in [tampered, tampered + "/cad", ({final _p = std.fs.Path.of(file).parent();
    _p?.toString() ?? "";
    })]) {
      if (!std.fs.Files.metadata(dir).isOk())
        std.fs.Files.createDirectory(dir).unwrap();
    }
    std.fs.Files.writeText(file, "ISO-10303-21; unreviewed replacement").unwrap();
    std.process.Environment.setVariable("MATERIA_HG_REFERENCE", tampered);
    var rejected = false;
    try {
      LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER).geometry();
    } catch (_:Exception) rejected = true;
    std.fs.Files.delete(file).unwrap();
    for (dir in [({final _p = std.fs.Path.of(file).parent();
    _p?.toString() ?? "";
    }), tampered + "/cad", tampered]) {
      std.fs.Files.delete(dir).unwrap();
    }
    check(rejected, "Reject unreviewed supplier bytes");
    std.process.Environment.setVariable("MATERIA_HG_REFERENCE",
      configured == null || configured == "" ? cache : configured);
    final report:Array<std.json.JsonValue> = [];
    for (size in [{profile: "HGH15CA", rail: "HGR15R", tap: 1.4}, {profile: "HGH25CA", rail: "HGR25R", tap: 2.5}]) {
      final block = LinearRailBlock.metric(size.profile,
        LinearRailBlock.SUPPLIER);
      final nominalBlock = LinearRailBlock.metric(size.profile);
      check(block.designation == nominalBlock.designation, "Drawing leaves the carriage part number " + size.profile);
      near(block.massProperties().mass,
        nominalBlock.massProperties().mass,
        "Drawing leaves the datasheet mass " + size.profile);
      final blockType = block.componentType();
      if (blockType == null) throw "Supplier carriage has no recipe type " + size.profile;
      final recreated = blockType.create(block.values());
      final preview = block.geometry();
      final restored = recreated.geometry();
      final envelope = block.geometry(Envelope);
      near(preview.volume(), restored.volume(), "Supplier carriage recipe round-trip " + size.profile);
      restored.close();
      final inside = envelope.intersect(preview);
      near(inside.volume(), preview.volume(), "Envelope contains the supplier exterior " + size.profile);
      inside.close();
      // The measured section, drilled at the 150 mm reference's 15/75/135 holes, reproduces the supplier rail.
      final raw = Part(Shape.importStep(materia.machine.catalog.SupplierLibraries.asset(cache,
        materia.machine.motion.HgReferenceData.hash(size.rail))));
      final supplierRail = raw.translated(Vector(0,
        0,
        75));
      raw.close();
      final spec = nominalBlock.spec;
      final bore = spec.railBore;
      final baseRail = LinearRail.measuredSection(size.rail, 150);
      final cutters:Array<Part> = [for (z in [15.0, 75, 135]) for (tool in [
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(0, 0, z), Vector.Y(),
          bore.through / 2, -spec.railHeight - 1, 1)),
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(0, 0, z), Vector.Y(),
          bore.counterbore / 2, -bore.depth, 1))
      ]) tool];
      final matched = baseRail.subtractAll(cutters);
      baseRail.close();
      for (tool in cutters) tool.close();
      final lost = supplierRail.subtract(matched);
      final added = matched.subtract(supplierRail);
      final difference = lost.volume() + added.volume();
      check(difference < 0.04,
        "Measured section and table bores reproduce the pinned " + size.rail + ": " + difference);
      lost.close();
      added.close();
      matched.close();
      for (length in [150.0, 237.0, 440.0, 600.0]) {
        final rail = LinearRail.metric(size.profile, length);
        final part = rail.geometry();
        final box = rail.geometry(Envelope);
        check(rail.drawing == LinearRail.MEASURED, "HG rails default to their measured section");
        final outside = part.subtract(box);
        check(outside.volume() < 0.001, "Rail drawing inside envelope");
        outside.close();
        box.close();
        for (z in [spec.blockLength / 2 + 1, length / 2, length - spec.blockLength / 2 - 1]) {
          final carriage = preview.translated(Vector(0, 0, z));
          final common = part.intersect(carriage);
          check(common.volume() < 0.001, "Measured rail clears the supplier carriage across travel " + size.profile);
          common.close();
          carriage.close();
        }
        for (z in rail.holePositions) {
          final through = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(0, 0, z),
            Vector.Y(), bore.through / 2 - 0.3, -spec.railHeight - 1, 1));
          final counter = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(0, 0, z),
            Vector.Y(), bore.counterbore / 2 - 0.3, -bore.depth + 0.01, 1));
          final a = part.intersect(through);
          final b = part.intersect(counter);
          check(a.volume() < 0.001 && b.volume() < 0.001, "Rail bores follow its mount connectors");
          a.close();
          b.close();
          through.close();
          counter.close();
        }
        part.close();
      }
      // All four tapped holes, independently of the connector coordinates.
      for (c in block.connectors()) {
        if (c.name.startsWith("mount")) {
          final hole = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(c.frame.x, 0,
            c.frame.z), Vector.Y(), size.tap, c.frame.y - 5, c.frame.y + 1));
          final common = preview.intersect(hole);
          check(common.volume() < 0.001, "Mount connector aligns with supplier tapped hole " + size.profile);
          common.close();
          hole.close();
        }
      }
      final nominalRail = LinearRail.metric(size.profile, 150,
        LinearRail.NOMINAL);
      final nominalEnvelope = nominalRail.geometry(Envelope);
      final mounted = preview.translated(Vector(0,
        0,
        75));
      final seated = supplierRail.intersect(mounted);
      near(seated.volume(), 0, "Supplier carriage seats on supplier rail " + size.profile);
      seated.close();
      final mismatch = nominalEnvelope.intersect(mounted);
      final overlap = mismatch.volume();
      mismatch.close();
      check(overlap > 1, "Comparison detects the rectangular rail envelope inside the supplier carriage");
      final nominalPreview = nominalBlock.geometry();
      report.push(materia.project.CanonicalJson.toJsonValue({
        profile: size.profile,
        rail: size.rail,
        supplierBlock: bounds(preview),
        nominalBlock: bounds(nominalPreview),
        supplierRail: bounds(supplierRail),
        measuredSupplierSymmetricDifferenceMm3: difference,
        rectangularRailWithSupplierBlockOverlapMm3: overlap
      }));
      if (size.profile == "HGH15CA") {
        final nominal = MachineAssembly();
        nominal.addComponent("rail", nominalRail);
        nominal.addComponent("carriage", nominalBlock, AssemblyFrames.translation(0, 0, 75));
        final supplier = MachineAssembly();
        supplier.addComponent("rail", BorrowedRail(supplierRail));
        supplier.addComponent("carriage", block, AssemblyFrames.translation(0, 0, 75));
        final measured = MachineAssembly();
        measured.addComponent("rail", LinearRail.metric(size.profile, 150));
        measured.addComponent("carriage", block, AssemblyFrames.translation(0, 0, 75));
        final comparison = MachineAssembly();
        comparison.include("nominal", nominal, AssemblyFrames.translation(-55, 0, 0));
        comparison.include("measured", measured);
        comparison.include("supplier", supplier, AssemblyFrames.translation(55, 0, 0));
        std.fs.Files.write(output + "comparison.mtrg",
          SceneArtifact.encode(AssemblyPreview.scene(comparison, "HGR15-HGH15CA-reference"))).unwrap();
      }
      nominalPreview.close();
      nominalEnvelope.close();
      mounted.close();
      supplierRail.close();
      preview.close();
      envelope.close();
    }
    std.fs.Files.writeText(output + "comparison.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        sizes: report,
        checkedLengths: [150,
          237, 440, 600],
        notes: [
          "Reference STEP exteriors are not load, preload or mass qualifications; masses and ratings come from the catalogue rows.",
          "Supplier carriages reach below the rail-top datum; the nominal carriage outline omits that volume."
        ]
      }),
      "  ")).unwrap();
    trace("One rail and one carriage recipe: measured sections, supplier exteriors, bores, tapped holes, envelopes and comparison export passed");
  }
}
private class BorrowedRail extends MachineComponent {
  public function new(final part:Part) {
    super("HIWIN-HGR15R-STEP-150", "Pinned HIWIN HGR15R 150 mm reference", "steel", true);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part return Part(part.shape.cloneShape());
}

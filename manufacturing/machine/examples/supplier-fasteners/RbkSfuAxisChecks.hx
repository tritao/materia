import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.PartRecordings;
import materia.machine.motion.BallNut;
import materia.machine.motion.NemaStepper;

private typedef TravelClearance = {travel_mm:Float, a:String, b:String, intersection_mm3:Float};
private typedef ScrewEngagement = {
  id:String,
  size:String,
  length_mm:Float,
  grip_mm:Float,
  engagement_mm:Float,
  available_depth_mm:Float,
  minimum_engagement_mm:Float,
  status:String,
  interfacePair:String
};

class RbkSfuAxisChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function pose(part:Part, f:AssemblyFrame):Part {
    final x = F.transformVector(f, 1, 0, 0);
    final z = F.transformVector(f, 0, 0, 1);
    return part.placed(Location(Plane(Vector(f.x, f.y, f.z),
      Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z))));
  }
  static function overlap(a:Part, b:Part):Float {
    final common = a.shape.common(b.shape);
    final v = common.subshapeCount(CadKit.ShapeKind.Solid) == 0 ? 0.0 : common.volume();
    common.close();
    return v;
  }
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    final dir = root + "/build/suppliers/vallder/";
    materia.machine.catalog.SupplierLibraries.setVallderDirectory(dir);
    final axis = RbkSfuAxis();
    final registry = RbkSfuAxis.registry();
    check(BallNut().overallLength == 45, "Legacy generic nut dimensions retained");
    check(axis.nut.overallLength == 46 && axis.nut.flangeOffset == 10 && axis.nut.flangeThickness == 10,
      "Supplier nut uses selected SKU drawing");
    final holes = axis.nut.boltPattern();
    check(holes.length == 6 && Math.abs(holes[0].x - 19 / Math.sqrt(2)) < 0.000001 && Math.abs(holes[1].x) < 0.000001,
      "Supplier nut uses drawing hole angles");
    axis.validate();
    trace("Axis assembled and validated");
    final saved = axis.encode();
    final loaded = MachineAssembly.decode(saved, registry);
    final before = axis.billOfMaterials().lines();
    final after = loaded.billOfMaterials().lines();
    before.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    after.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    check(materia.project.CanonicalJson.write(before) == materia.project.CanonicalJson.write(after),
      "Complete axis BOM survives reload");
    final state = AssemblyState(loaded.definition());
    final prototypes:Map<String, Part> = [];
    final entries = loaded.components();
    for (entry in entries) {
      final key = entry.component.geometryKey();
      if (!prototypes.exists(key)) {
        final p = entry.component.geometry();
        check(p.valid(), "Valid component geometry " + entry.id);
        prototypes.set(key, p);
      }
    }
    trace("All component solids generated");
    final motor = NemaStepper.model("OPENBUILDS-NEMA23-56");
    final motorPart = motor.geometry();
    for (point in motor.boltPattern()) {
      final driver = PartRecordings.evaluate(b -> b.cylinderZ(2.5, -motor.bodyLength - 10, -5.6, point.x, point.y));
      check(overlap(motorPart, driver) < 0.001, "Rear axial driver clears motor housing");
      driver.close();
    }
    motorPart.close();
    final comparisons:Array<Array<String>> = [
      ["rbk", "screw"],
      ["rbk", "coupling"],
      ["rbk", "base"],
      ["bf12", "screw"],
      ["bf12", "base"],
      ["coupling", "motor"],
      ["coupling", "screw"],
      ["ballNut", "screw"],
      ["ballNut", "bracket"],
      ["bracket", "base"],
      ["bracket", "riserLeft"],
      ["bracket", "riserRight"],
      ["carriage", "rbk"],
      ["carriage", "bf12"],
      ["blockLeft", "railLeft"],
      ["blockRight", "railRight"],
      ["blockLeft", "riserLeft"],
      ["blockRight", "riserRight"],
      ["blockLeft", "carriage"],
      ["blockRight", "carriage"],
      ["blockLeft", "bracket"],
      ["blockRight", "bracket"]
    ];
    for (h in axis.hardware) {
      if (h.interfacePair == "motor/rbk") {
        comparisons.push(["motor", h.id]);
        comparisons.push(["motor", h.id + "-washer"]);
      }
    }
    // Actual block wings and seals can encounter nearby fasteners omitted by the old envelope.
    for (h in axis.hardware) {
      if (h.interfacePair == "riser/base") {
        for (side in ["Left", "Right"]) {
          comparisons.push(["block" + side, h.id]);
        }
      }
      if (h.interfacePair == "carriage/block") comparisons.push(["carriage", h.id]);
      if (h.interfacePair == "nut/bracket") comparisons.push(["ballNut", h.id]);
      if (h.interfacePair == "rbk/base") comparisons.push(["rbk", h.id]);
      if (h.interfacePair == "bf12/base") comparisons.push(["bf12", h.id]);
    }
    final results:Array<TravelClearance> = [];
    var failures = 0;
    for (travel in [0.0, 100, 200]) {
      axis.setTravel(state, travel);
      final poses = loaded.solvedPoses(state);
      final world:Map<String, Part> = [];
      final bracketPose = poses.get("bracket");
      check(bracketPose != null && Math.abs(bracketPose.z - 140 - travel) < 0.000001,
        "Carriage follows commanded travel");
      check(Math.abs(state.joint("screwTurn") + travel * 2 * Math.PI / 5) < 0.000001,
        "5 mm lead drives screw rotation");
      for (entry in entries) {
        final proto = prototypes.get(entry.component.geometryKey());
        final entryPose = poses.get(entry.id);
        if (proto == null || entryPose == null) throw "Missing prototype or pose for " + entry.id;
        world.set(entry.id, pose(proto, entryPose));
      }
      for (pair in comparisons) {
        final a = world.get(pair[0]);
        final b = world.get(pair[1]);
        if (a == null || b == null) throw 'Missing posed solid for ${pair[0]}/${pair[1]}';
        final v = overlap(a, b);
        results.push({travel_mm: travel, a: pair[0], b: pair[1], intersection_mm3: v});
        if (v > 0.001) failures++;
      }
      if (travel == 0 && std.process.Environment.arguments().contains("--export-step")) {
        final shapes:Array<Shape> = [];
        for (p in world) shapes.push(p.shape);
        final compound = Shape.compound(shapes);
        compound.exportStep(dir + "rbk-sfu1605-axis.step");
        compound.close();
      }
      for (p in world) p.close();
      trace('Travel checked: $travel mm; accumulated clashes: $failures');
    }
    final engagements:Array<ScrewEngagement> = [];
    for (h in axis.hardware) {
      final clamp = h.interfacePair.startsWith("coupling/");
      final valid = clamp ? h.engagement > 0
        && h.engagement < 1 : h.engagement >= h.minimumEngagement && h.engagement <= h.availableDepth;
      final status = valid ? "nominal_dimensions_pass" : "review_required";
      engagements.push({
        id: h.id,
        size: h.size,
        length_mm: h.length,
        grip_mm: h.grip,
        engagement_mm: h.engagement,
        available_depth_mm: h.availableDepth,
        minimum_engagement_mm: h.minimumEngagement,
        status: status,
        interfacePair: h.interfacePair
      });
      check(status == "nominal_dimensions_pass", "Nominal screw engagement " + h.id);
    }
    std.fs.Files.writeText(dir + "rbk-sfu1605-axis.assembly.json", saved).unwrap();
    std.fs.Files.writeText(dir + "rbk-sfu1605-axis.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(before), "  ")).unwrap();
    std.fs.Files.writeText(dir + "rbk-sfu1605-axis-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        schema_version: 2,
        compatibility_basis: "supplier_intended",
        custom_end_machining: false,
        clearance_checks: results,
        geometry_clashes: failures,
        fasteners: engagements,
        reference_discrepancies: [
          "RBK CAD outer sleeve/bearing stack spans 25.5 mm versus standard 25 mm plain journal; screw unchanged",
          "SFU1605 nut SKU1035001 uses 46 mm drawing length; 42 mm calculator value not used"
        ],
        limits: [
          "Nominal CAD clearance checks do not establish bearing preload or shaft fit tolerances",
          "Motor is the bd_warehouse OpenBuilds NEMA23 reference, not the StepperOnline or Leadshine product",
          "HGH15CA mounting threads use the Vallder M4x5 table; detailed CAD is the pinned HIWIN distributor reference, not Vallder CAD; fabricated aluminium taps use 1.5D nominal minimum engagement",
          "Small screw end fillets/chamfers and grease fitting are not modeled"
        ]
      }),
      "  ")).unwrap();
    for (p in prototypes) p.close();
    check(failures == 0, "Axis model clashes require review; see rbk-sfu1605-axis-checks.json");
    trace("Drawing-based SFU1605 axis geometry, travel, engagement and persistence checks passed");
  }
}

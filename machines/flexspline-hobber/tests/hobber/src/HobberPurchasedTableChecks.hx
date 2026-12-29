import hobber.HobberComponents;
import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PrecisionRotaryAxis;
import materia.machine.assembly.PurchasedRotaryTable;
import materia.machine.component.ComponentValues;
import materia.machine.hobbing.RotaryTable;
import materia.machine.motion.CrossedRollerBearing;
import materia.machine.motion.EncoderPart;
import materia.machine.motion.PurchasedRotaryPart;
import materia.machine.motion.TorqueMotor;
import materia.stock.hobbing.HobbingAxes;
import materia.stock.hobbing.errors.HobbingErrorSource;
import materia.stock.hobbing.errors.RingCompliance;

/** Interface/persistence, services and conditional analytic pitch screening; not a full HB11 cut. */
class HobberPurchasedTableChecks {
  static var count = 0;
  static function check(ok:Bool, label:String):Void {
    count++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, tol:Float, label:String):Void check(Math.abs(a - b) <= tol, '$label: $a / $b');
  public static function screen(axis:PrecisionRotaryAxis, s:materia.gear.GearSpec):std.json.JsonValue {
    final data = axis.specification();
    final r = s.pitchRadius();
    final angular:Array<{id:String, amplitude:Float, order:Float}> = [
      {id: "absoluteAccuracy", amplitude: data.number("absoluteAccuracy"), order: 4},
      {id: "interpolationError", amplitude: data.number("interpolationError"), order: 4096},
      {id: "speedRipple", amplitude: data.number("speedRipple"), order: 1},
      {
        id: "coggingTorque",
        amplitude: data.number("coggingTorque") / data.number("servoTorsionalStiffness"),
        order: 48
      },
      {
        id: "sealDragRipple",
        amplitude: data.number("sealDragRipple") / data.number("servoTorsionalStiffness"),
        order: 2
      }
    ];
    var sum = 0.0;
    var pitch = 0.0;
    for (row in angular) {
      sum += row.amplitude;
      pitch += 2 * r * row.amplitude * Math.abs(Math.sin(row.order * Math.PI / s.teeth)) * 1000;
    }
    final radial = data.number("radialRunout") + 2 * 16.989670571379065 / data.number("radialStiffness");
    final rows:Array<std.json.JsonValue> = [];
    var worst = 1;
    for (pair in [
      {key: "Fp", value: 2 * r * sum * 1000 + radial * 1000},
      {key: "fp", value: pitch + radial * 1000 * Math.sin(Math.PI / s.teeth)},
      {key: "Fr", value: radial * 1000}
    ]) {
      final grade = materia.gear.Iso1328.grade(s, pair.key, pair.value);
      if (grade == null) worst = 12;
      else worst = Math.max(worst, grade).toInt();
      rows.push(materia.project.CanonicalJson.toJsonValue({
        parameter: pair.key,
        boundUm: pair.value,
        extrapolatedGrade: grade,
        class6LimitUm: materia.gear.Iso1328.tolerance(s, pair.key, 6)
      }));
    }
    final available = materia.gear.Iso1328.tolerance(s,
      "Fp", 6) / (2 * r * 1000) - sum + data.number("speedRipple") - radial / (2 * r);
    return materia.project.CanonicalJson.toJsonValue({
      scope: "Conditional analytic table-only pitch/runout bound, not a cut-derived or overall gear grade. Harmonics/phases/compliance assumed. Full source/combined HB11 cut remains open.",
      conditionalWorstPitchGrade: worst > 11 ? null : worst,
      isoClass: null,
      outsideIsoScope: materia.gear.Iso1328.outsideScope(s),
      rows: rows,
      harmonicPhaseBounds: angular,
      sealMeanPhaseOffsetRad: data.number("sealDrag") / data.number("servoTorsionalStiffness"),
      maximumOncePerTurnSpeedRippleFractionForClass6Fp: Math.max(0, available),
      forceBasis: "HB10 measured radial gash-window peak 16.989670571 N; not tangential force or instantaneous peaks",
      fields: data.report()
    });
  }
  public static function run():Void {
    final bought = PurchasedRotaryTable();
    final built = RotaryTable(TorqueMotor(ComponentValues().setNumber("torqueConstant",
      2).setNumber("backEmfConstant",
      2 / Math.sqrt(3))),
      CrossedRollerBearing(ComponentValues().setNumber("outside", 220).setNumber("bore",
      180).setNumber("height",
      20)));
    final choices:Array<PrecisionRotaryAxis> = [bought, built];
    final reports:Array<std.json.JsonValue> = [];
    for (axis in choices) {
      final assembly = axis.assembly();
      final spec = axis.specification();
      final restored = MachineAssembly.decode(assembly.encode(),
        HobberComponents.registry());
      check(restored.components().length == assembly.components().length,
        "rotary form persists its mechanical occurrences");
      final def = assembly.definition();
      check(def.joints.count(j -> j.id == "C") == 1, "rotary form has one C joint");
      check(assembly.components().filter(m -> m.id == spec.drivePart)[0].component.motorDrive() != null,
        "rotary form drive resolves");
      check(((assembly.components().filter(m -> m.id == spec.encoderPart)[0].component) is EncoderPart),
        "rotary form encoder resolves");
      for (row in spec.all()) check(row.reason != "" && row.basis != null, "every rotary field retains provenance");
      final machine = FlexsplineHobber(null, 12, false, axis);
      final poses = machine.solvedPoses();
      final platenPose = poses.get("table/platen");
      if (platenPose == null) throw "Missing table/platen pose";
      final face = F.compose(platenPose,
        F.translation(0,
        0,
        assembly.components().filter(m -> m.id
        == "platen")[0].component.parameterNumber(axis == bought ? "faceThickness" : "height")));
      near(face.z, 865, 1e-7, "both table faces at floor865");
      near(machine.workOrigin.z, 1000, 1e-7, "both work bands at floor1000");
      reports.push(materia.project.CanonicalJson.toJsonValue({
        form: axis == bought ? "purchased" : "built",
        prediction: screen(axis, machine.spec)
      }));
    }
    near(bought.massProperties().mass, 52, 1e-9, "catalogue unit mass shared across physical envelopes");
    final lines = bought.billOfMaterials().lines();
    check(lines.length == 1 && lines[0].quantity == 1, "one complete purchased table BOM line");
    final measured = PurchasedRotaryTable(ComponentValues().setNumber("radialRunout",
      0.001).setToken("radialRunoutBasis",
      "Measured").setToken("radialRunoutReason",
      "Explicit bench test fixture"));
    final saved = MachineAssembly.decode(measured.encode(), HobberComponents.registry());
    final part = cast(saved.components().filter(m -> m.id == "housing")[0].component, PurchasedRotaryPart);
    near(part.axis.number("radialRunout"), 0.001, 0, "measured value persists");
    check(part.axis.basis("radialRunout") == materia.material.ValueBasis.Measured, "Measured basis persists");
    final m = FlexsplineHobber();
    final cache = materia.machine.assembly.PosedParts();
    final poses = m.solvedPoses();
    final cylinder = materia.machine.component.PartRecordings
      .evaluate(b -> b.placeFrame(b.cylinderZ(19.99, -590, HobberSkeleton.reference().nativeTableFace + 20),
      HobberSkeleton.reference().workFrame()));
    {
      defer {
        cylinder.close();
        cache.close();
      }
      for (member in m.components()) {
        if (member.id.startsWith("table/") || member.id == "bed/casting"
          || member.id == "bed/tablePlate" || member.id == "mandrel") {
          final memberPose = poses.get(member.id);
          if (memberPose == null) throw "Missing pose for " + member.id;
          final shape = cache.posed(member.component,
            memberPose);
          final v = materia.machine.assembly.PosedParts.sharedVolume(shape,
            cylinder);
          shape.close();
          check(v < 0.001, '40 mm union access blocked by ${member.id}');
        }
      }
    }
    final ring = RingCompliance(m.spec.rootRadius() - 0.3,
      0.6,
      m.spec.faceWidth,
      210000,
      1000,
      "explicit test support");
    final sync = HobbingErrorSource("sync",
      "test",
      "zero test sync",
      (t, a) -> a);
    final errors = FlexsplineHobberErrors.sources(m,
      t -> 16.989670571, ring, sync);
    final seal = errors.filter(e -> e.id == "table-seal-drag")[0];
    check(seal != null, "explicit seal-drag source present");
    final q = HobbingAxes(46, 0, 4, 0, 0, 0);
    near(seal.apply(0, q).c, -0.6 / 200000, 1e-15, "seal mean plus ripple uses torsional stiffness");
    check(errors.length == 21, "all bought-table sources feed HB11");
    println("PURCHASED_TABLE_PASS " + materia.project.CanonicalJson.write({
      assertions: count,
      purchaseFields: bought.specification().report(),
      forms: reports,
      geometryInterface: "provisional until vendor drawing; 6 bar air and encoder/driver services declared, no hydraulic/clamp solver",
      unionClearDiameterMm: 39.98
    }));
  }
}

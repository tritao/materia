import materia.stock.hobbing.errors.HobbingErrorSource;
import materia.stock.hobbing.errors.RingCompliance;

typedef HobberBudgetOptions = {
  @:optional final radialStep:Float;
  @:optional final axialStep:Float;
  @:optional final tolerance:Float;
  @:optional final inspection:Null<materia.gear.GearInspection>;
  @:optional final motionKnots:Null<Array<Float>>;
  @:optional final threads:Int;
}

/** HB11 adapter: amplitudes read from installed parts. Runout fields interpreted
    as TIR, eccentricity fields as offset amplitude. Harmonic shapes/phases assumed.
    Runtime sync and supported blank compliance must be supplied explicitly. */
class FlexsplineHobberErrors {
  public static function sources(machine:FlexsplineHobber,
      radialForce:(Float) -> Float,
      wall:RingCompliance,
      sync:HobbingErrorSource):Array<HobbingErrorSource> {
    if (sync.id != "sync") throw "hobber budget needs an explicitly identified runtime/diagnostic sync source";
    if (Math.abs(wall.radius - (machine.spec.rootRadius() - wall.wall / 2)) > 1e-8
      || Math.abs(wall.width - machine.spec.faceWidth) > 1e-8) {
      throw "wall compliance does not match blank geometry";
    }
    final table = machine.tableSpec;
    final arbor = machine.spindle.arbor;
    final tool = machine.hob;
    final pivotDepth = machine.mandrel.parameterNumber("workSeat") + table.number("pivotBelowFace");
    final tablePart = "table/" + table.errorPart;
    final encoderPart = "table/" + table.encoderPart;
    final outboard = machine.components().filter(m -> m.id
      == "outboard")[0].component as? materia.machine.hobbing.OutboardSupport
      ?? throw Exception("Expected OutboardSupport component for outboard");
    final supportRadial = HobbingErrorSource.hobRadial("outboard", outboard.parameterNumber("radialRunout"));
    final radial = HobbingErrorSource.hobRadial("spindle/arbor", arbor.parameterNumber("radialRunout"));
    final toolRadial = HobbingErrorSource.hobRadial("hob", tool.parameterNumber("radialRunout"));
    final axial = HobbingErrorSource.hobAxial("spindle/arbor", arbor.parameterNumber("axialRunout"));
    final toolAxial = HobbingErrorSource.hobAxial("hob", tool.parameterNumber("axialRunout"));
    if (Math.abs(tool.design.rake) > 1e-12
      && tool.parameterNumber("profileError") > 0) {
      throw "assumed profile waveform supports zero rake only";
    }
    final sources = [
      HobbingErrorSource.workEccentricity("mandrel",
        "mandrel", machine.mandrel.eccentricity),
      HobbingErrorSource.workEccentricity("table-radial",
        tablePart,
        Math.max(0, table.number("radialRunout") / 2 - table.number("radialNrro"))),
      HobbingErrorSource.tableAxial(tablePart,
        Math.max(0, table.number("axialRunout") - 2 * table.number("axialNrro"))),
      HobbingErrorSource.tableTilt(tablePart,
        table.number("momentStiffness"),
        pivotDepth,
        pivotDepth + machine.spec.faceWidth / 2,
        radialForce),
      HobbingErrorSource.encoder(encoderPart,
        0,
        50), // net positioning data already includes installed encoder eccentricity
      HobbingErrorSource.graduation(encoderPart,
        table.number("absoluteAccuracy"), 4),
      radial,
      axial,
      HobbingErrorSource("tool-radial",
        toolRadial.part,
        toolRadial.basis,
        toolRadial.apply),
      HobbingErrorSource("tool-axial",
        toolAxial.part,
        toolAxial.basis,
        toolAxial.apply),
      HobbingErrorSource.profile("hob",
        tool.parameterNumber("profileError"),
        tool.design.axialPitch),
      sync,
      HobbingErrorSource("outboard-radial",
        "outboard",
        supportRadial.basis + "; parallel-axis approximation, no shaft bending",
        supportRadial.apply),
      wall.source("blank + mandrel contact",
        radialForce)
    ];
    // Additional purchased/built table disturbances retain their individual provenance.
    function angular(id:String, field:String, order:Float, amplitude:Float):Void {
      sources.push(HobbingErrorSource(id,
        tablePart,
        field + "="
        + table.number(field) + " " + table.basis(field) + "; " + table.reason(field) + "; assumed order "
        + order,
        (t, a) -> materia.stock.hobbing.HobbingAxes(a.x,
        a.y,
        a.z,
        a.a,
        a.b,
        a.c + amplitude * Math.sin(order * a.c),
        a.offset)));
    }
    angular("table-interpolation", "interpolationError", 4096, table.number("interpolationError"));
    angular("table-speed-ripple",
      "speedRipple", 1, table.number("speedRipple")); // integrate fractional sinusoidal speed ripple per C radian
    angular("table-cogging",
      "coggingTorque",
      48,
      table.number("coggingTorque") / table.number("servoTorsionalStiffness"));
    sources.push(HobbingErrorSource("table-seal-drag",
      tablePart,
      "Assumed closed-loop compliance: mean drag "
      + table.number("sealDrag") + " N m + twice-turn ripple " + table.number("sealDragRipple")
      + " N m, divided by " + table.number("servoTorsionalStiffness") + " N m/rad; " + table.reason("sealDrag"),
      (t, a) -> materia.stock.hobbing.HobbingAxes(a.x,
      a.y,
      a.z,
      a.a,
      a.b,
      a.c - (table.number("sealDrag")
      + table.number("sealDragRipple") * Math.cos(2 * a.c)) / table.number("servoTorsionalStiffness"),
      a.offset)));
    sources.push(HobbingErrorSource("table-nrro-radial", tablePart,
      "Assumed non-repeating quasiperiodic bounded radial surrogate; periodic share reduced to retain total TIR; "
      + table.reason("radialNrro"), (t,
      a) -> {
        final offset = a.offset?.copy() ?? materia.stock.hobbing.HobbingPoseOffset();
        offset.workX += table.number("radialNrro") * Math.cos(a.c * 1.41421356237);
        offset.workY += table.number("radialNrro") * Math.sin(a.c * 1.41421356237);
        return materia.stock.hobbing.HobbingAxes(a.x, a.y, a.z, a.a, a.b, a.c, offset);
      }));
    sources.push(HobbingErrorSource("table-nrro-axial",
      tablePart, "Assumed non-repeatable bounded axial sequence; " + table.reason("axialNrro"), (t,
      a) -> {
        final offset = a.offset?.copy() ?? materia.stock.hobbing.HobbingPoseOffset();
        offset.workZ += table.number("axialNrro") * Math.sin(a.c * 1.41421356237);
        return materia.stock.hobbing.HobbingAxes(a.x, a.y, a.z, a.a, a.b, a.c, offset);
      }));
    sources.push(HobbingErrorSource("table-radial-compliance",
      tablePart, "Assumed Fr/radialStiffness; " + table.reason("radialStiffness"), (t,
      a) -> {
        final offset = a.offset?.copy() ?? materia.stock.hobbing.HobbingPoseOffset(),
          d = radialForce(t) / table.number("radialStiffness");
        offset.workX += d * Math.cos(a.c);
        offset.workY -= d * Math.sin(a.c);
        return materia.stock.hobbing.HobbingAxes(a.x, a.y, a.z, a.a, a.b, a.c, offset);
      }));
    final members = machine.components();
    return [for (source in sources) {
      var basis = source.basis;
      if (source.id.startsWith("table-")
        || source.part.startsWith("table/")) {
        basis += "; installed rotary-axis field provenance: "
          + materia.project.CanonicalJson.write(table.report());
      }
      for (member in members) {
        if (member.id == source.part) {
          final part = materia.machine.component.EngineeringMetadata.of(member.component);
          if (part == null) continue;
          basis += '; part errors basis ${part.errorsBasis}; source ${part.source}';
        }
      }
      HobbingErrorSource(source.id, source.part, basis, source.apply, source.warp);
    }];
  }
  /** at() is the baseline motion. Provide measured C-minus-baseline sync once,
      and an explicitly stated HB10 radial-force history / support model. */
  public static function budget(machine:FlexsplineHobber,
      at:(Float) -> materia.stock.hobbing.HobbingAxes,
      passes:Array<materia.stock.hobbing.GashPass>,
      radialForce:(Float) -> Float,
      wall:RingCompliance,
      sync:HobbingErrorSource,
      ?options:HobberBudgetOptions):materia.gear.ErrorBudget {
    final radialStep = options?.radialStep ?? 0.005;
    final axialStep = options?.axialStep ?? 0.1;
    final tolerance = options?.tolerance ?? 0.000025;
    final inspection = options?.inspection;
    final motionKnots = options?.motionKnots;
    final threads = options?.threads ?? 8;
    final span = Math.ceil(machine.hob.parameterNumber("height") / (2 * machine.hob.design.axialPitch)) + 2;
    return materia.stock.hobbing.errors.HobbingErrorJob({
      spec: machine.spec,
      hob: machine.hob.design,
      at: at,
      passes: passes,
      sources: sources(machine, radialForce, wall, sync),
      wall: wall.wall,
      radialStep: radialStep,
      axialStep: axialStep,
      firstTooth: -span,
      lastTooth: span,
      tolerance: tolerance,
      inspection: inspection,
      motionKnots: motionKnots,
      threads: threads
    }).budget();
  }
}

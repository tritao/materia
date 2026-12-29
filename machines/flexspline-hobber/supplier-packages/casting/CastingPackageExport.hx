import hobber.HobberSkeleton;
import hobber.MineralCastBed;
import hobber.MineralCastColumn;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertStages.InsertStage;
import materia.machine.assembly.PosedParts;
import materia.machine.structural.CastInsert;
import materia.machine.structural.CastingCavityCad;
import materia.machine.structural.MineralFoundation;
import materia.machine.tooling.CastingSectionContours;
import materia.project.FileAccess;

private typedef PackageBounds = {min:Array<Float>, max:Array<Float>};

/** One distinct insert's STEP file; `quantity` is counted once every placement is known. */
private typedef InsertStep = {
  var step:String;
  var body:Any;
  var stockMassKg:Float;
  var localBounds:PackageBounds;
  var firstPlacement:String;
  var quantity:Int;
}

/** Writes one mineral casting of FlexsplineHobber (the base or the column) for a casting supplier: STEP of the
    as-cast body, STEP of the body with its cast-in steel (full and light), a STEP of each distinct insert, exact
    sections of the body, and <kind>-package.json for casting_package.py. Both castings are built by the same
    MineralCastBed / MineralCastColumn FlexsplineHobber installs.
    Usage: hl main.hl <output dir> bed|column. Each run takes one to a few minutes (it runs the full anchor sizing). */
class CastingPackageExport {
  static inline final SECTION_ARC = 5.0;
  static final STAGE = InsertStage.BeforeCasting;

  static function pt(p:{x:Float, y:Float, z:Float}):Array<Float> return [p.x, p.y, p.z];

  static function axes(pose:AssemblyFrame):{x:Array<Float>, y:Array<Float>, z:Array<Float>} return {
    x: pt(F.transformVector(pose, 1, 0, 0)),
    y: pt(F.transformVector(pose, 0, 1, 0)),
    z: pt(F.transformVector(pose, 0, 0, 1))
  };

  static function boxJson(b:PosedParts.PartBox):PackageBounds return {
    min: [b.minX, b.minY, b.minZ],
    max: [b.maxX, b.maxY, b.maxZ]
  };

  static function bodyJson(body:InsertBody):Any return switch body {
    case Primitive(Box(w, d, h)):
      {kind: "box", width: w, depth: d, height: h};
    case Primitive(Cylinder(d, h)):
      {kind: "cylinder", diameter: d, height: h};
    case CrimpedSocket(Cylinder(d, h), tail):
      {
        kind: "crimped-socket",
        diameter: d,
        boreLength: h,
        tailLength: tail.length,
        tailWidth: tail.width,
        tailThickness: tail.thickness
      };
    default:
      throw "unexpected insert body";
  };

  static function holeJson(pose:AssemblyFrame, hole:materia.casting.InsertHole, beforeCasting:Array<String>):Any {
    final at = F.compose(pose, hole.frame);
    final thread = hole.thread;
    return {
      id: hole.id,
      entry: pt({x: at.x, y: at.y, z: at.z}),
      direction: pt(F.transformVector(at, 0, 0, 1)),
      diameter: hole.diameter,
      depth: hole.depth,
      extent: '${hole.extent}',
      thread: thread?.designation,
      threadClass: thread?.toleranceClass,
      threadPitch: thread?.pitch,
      tapDrill: hole.tapDrill,
      threadDepth: hole.threadDepth,
      clearanceDiameter: hole.clearanceDiameter,
      counterbore: hole.counterbore,
      relief: hole.relief,
      route: beforeCasting.contains(hole.id) ? "before casting (in the pour)" : "after casting"
    };
  }

  /** Section of the as-cast body, world coordinates, arcs sampled. */
  static function section(body:materia.cad.modeling.Part, name:String, axis:String, offset:Float):Any {
    final direction = if (axis == "x") {x: 1.0, y: 0.0, z: 0.0} else if (axis == "y") {x: 0.0, y: 1.0, z: 0.0} else {
      x: 0.0,
      y: 0.0,
      z: 1.0
    };
    final plane = F.compose(F.translation(direction.x * offset, direction.y * offset, direction.z * offset),
      CastingSectionContours.normalFrame(direction, name));
    final contours = CastingSectionContours.section(body, plane, name);
    return {id: name,
      axis: axis,
      offset: offset,
      contours: [for (c in contours) {depth: c.depth,
      points: {final out: Array<Array<Float>> = [];
    for (s in c.contour) {
      var local:Array<{x:Float, y:Float}> = [];
      if ('${s.kind}'.toLowerCase() == "line") {
        local = [s.start, s.end];
      }
      else {
        final n = Math.max(2, Math.ceil(Math.abs(s.sweep) * 180 / Math.PI / SECTION_ARC)).toInt();
        final centre = s.center;
        if (centre == null) throw "arc without centre";
        final a0 = Math.atan2(s.start.y - centre.y, s.start.x - centre.x);
        final r = Math.sqrt(Math.pow(s.start.x - centre.x, 2) + Math.pow(s.start.y - centre.y, 2));
        for (i in 0...n + 1) {
          local.push({
            x: centre.x + r * Math.cos(a0 + s.sweep * i / n),
            y: centre.y + r * Math.sin(a0 + s.sweep * i / n)
          });
        }
      }
      for (p in local) {
        final w = pt(F.transformPoint(plane, p.x, p.y, 0));
        if (out.length == 0 || Math.abs(out[out.length - 1][0] - w[0]) + Math.abs(out[out.length - 1][1] - w[1])
          + Math.abs(out[out.length - 1][2] - w[2]) > 1e-9) {
          out.push(w);
        }
      }
    }
    out;
    }}]};
  }

  static function main() run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length != 2
      || (args[1] != "bed" && args[1] != "column")) {
      throw "usage: hl main.hl <output dir> bed|column";
    }
    final dir = args[0];
    final kind = args[1];
    FileAccess.createDirectory(dir);
    FileAccess.createDirectory(dir + "/inserts");
    final began = std.time.Clock.unixTime();
    final foundation:MineralFoundation = kind == "bed"
      ? MineralCastBed(HobberSkeleton.reference()) : MineralCastColumn(HobberSkeleton.reference());
    final sized = std.time.Clock.unixTime() - began;
    final body = foundation.body;
    final cache = PosedParts();
    final closers:Array<materia.cad.modeling.Part> = [];
    final dims = HobberSkeleton.reference().foundationDimensions(kind);
    final asCast = body.asCastGeometry();
    closers.push(asCast);
    final bounds = PosedParts.boxOf(asCast);
    final byWeight = body.castingByWeight();
    final volume = asCast.volume();
    final mass = byWeight.kg;
    final physical = materia.material.MaterialLibrary.require("mineral-cast").physical;
    asCast.shape.exportStep('$dir/$kind-casting.step');

    // Cavities: every design cut that reaches the body, except the insert recesses (listed with their inserts).
    final cavities:Array<Any> = [];
    final recesses:Array<Any> = [];
    final features = body.castingFeatures();
    for (cavity in body.finishedCavities()) {
      final feature = features.filter(f -> f.id == cavity.featureId)[0];
      final part = CastingCavityCad.part(cavity);
      final b = PosedParts.boxOf(part);
      final row = {
        id: cavity.featureId,
        kind: '${feature.kind}',
        openings: [for (o in feature.openings) o.target],
        owner: feature.owner,
        draftDegrees: feature.draft.degrees,
        cornerRadius: feature.cornerRadius,
        volumeMm3: part.volume(),
        min: [b.minX, b.minY, b.minZ],
        max: [b.maxX, b.maxY, b.maxZ]
      };
      part.close();
      if (feature.kind == InsertRecess) recesses.push(row);
      else cavities.push(row);
    }

    // Inserts: distinct geometries get one STEP each; every placement is listed.
    final posed:Array<materia.cad.Shape> = [];
    final posedLight:Array<materia.cad.Shape> = [];
    final inserts:Array<Any> = [];
    posed.push(asCast.shape);
    posedLight.push(asCast.shape);
    final files:Map<String, String> = [];
    final quantity:Map<String, Array<Int>> = [];
    final used:Map<String, Bool> = [];
    final steps:Array<InsertStep> = [];
    var tablePosition:Null<Array<Float>> = null;
    // Identical steel (same body, holes, origin and stock) shares one STEP file.
    function keyOf(part:CastInsert):String return part.parameterToken("body") + "|" + part.parameterToken("holes") + "|"
      + part.parameterToken("origin") + "|" + part.parameterToken("stockMaterial");
    function slug(text:String):String return text.toLowerCase().replace(" ", "-").replace("hobber-",
      "").replace(kind + "-", "");
    final counts:Map<String, Array<Int>> = [];
    for (row in foundation.insertLocations()) {
      final k = keyOf(row.part);
      if (!counts.exists(k)) counts.set(k, [0]);
      counts.get(k)[0]++;
    }
    for (row in foundation.insertLocations()) {
      final service = row.part;
      final spec = service.insertSpec();
      final raw = CastInsert(service.values().copy().setToken("buildStage", STAGE));
      final key = keyOf(service);
      final local = cache.local(raw);
      if (!files.exists(key)) {
        final countEntry = counts.get(key);
        if (countEntry == null) throw 'Missing insert count for $key';
        final base = countEntry[0] > 1
          ? slug(service.parameterToken("label")) : slug(service.parameterToken("partId") == ""
          ? service.parameterToken("label") : service.parameterToken("partId"));
        var name = base;
        var n = 1;
        while (used.exists(name)) name = base + "-" + (++n);
        used.set(name, true);
        final step = 'inserts/$kind-insert-$name.step';
        files.set(key, step);
        quantity.set(key, [0]);
        local.shape.exportStep(dir + "/" + step);
        final lb = PosedParts.boxOf(local);
        steps.push({
          step: step,
          body: bodyJson(spec.body),
          stockMassKg: raw.massProperties().mass,
          localBounds: boxJson(lb),
          firstPlacement: row.id,
          quantity: 0
        });
      }
      final qtyEntry = quantity.get(key);
      if (qtyEntry == null) throw 'Missing insert quantity for $key';
      qtyEntry[0]++;
      final placed = cache.posed(raw, row.pose);
      closers.push(placed);
      final box = PosedParts.boxOf(placed);
      posed.push(placed.shape);
      posedLight.push(placed.shape);
      final lb = PosedParts.boxOf(local);
      final before = [for (h in materia.casting.InsertStages.holes(spec, STAGE)) h.id];
      final origin:Any = switch spec.origin {
        case Fabricated(m):
          {
            kind: "made by us or the foundry from bar",
            process: '${service.bom.manufacturingProcess}',
            material: '${m.material.grade}'
          };
        case Catalogue(p):
          {
            kind: "bought catalogue part",
            manufacturer: p.manufacturer,
            reference: p.reference,
            document: p.document,
            geometryBasis: '${p.geometryBasis}'
          };
      };
      final finish = service.parameterToken("finish");
      final topZ = lb.maxZ;
      var datum:Null<Any> = null;
      if (finish == "ground-after-casting" || finish == "machined-after-casting"
        || finish == "replicated-after-casting") {
        datum = {
          id: row.id + "/mount",
          normal: pt(F.transformVector(row.pose, 0, 0, 1)),
          point: pt(F.transformPoint(row.pose, 0, 0, topZ)),
          finish: finish
        };
      }
      final anchors = materia.machine.structural.InsertAnchorGeometry.components(spec);
      final anchorRows:Array<Any> = [];
      for (a in anchors) {
        final ap = F.compose(row.pose, a.pose);
        final moved = cache.posed(a.part, ap);
        closers.push(moved);
        moved.shape.setThreadedFaces([]);
        posed.push(moved.shape);
        anchorRows.push({
          id: a.anchorId,
          description: a.part.bom.description,
          massKg: a.part.massProperties().mass,
          partNumber: a.part.bom.partNumber,
          position: pt({x: ap.x, y: ap.y, z: ap.z}),
          direction: pt(F.transformVector(ap, 0, 0, 1))
        });
      }
      final position = pt({x: row.pose.x, y: row.pose.y, z: row.pose.z});
      if (row.id == "tablePlate") tablePosition = position;
      inserts.push({
        id: row.id,
        role: service.parameterToken("role"),
        label: service.parameterToken("label"),
        partId: service.parameterToken("partId"),
        partNumber: service.bom.partNumber,
        description: service.bom.description,
        step: files.get(key),
        body: bodyJson(spec.body),
        material: service.materialSpec(),
        stockMaterial: service.parameterToken("stockMaterial"),
        minimumTensileStrengthMPa: service.insertMaterial().minimumTensileStrengthMPa,
        origin: origin,
        finish: finish,
        massKg: raw.massProperties().mass,
        position: position,
        axes: axes(row.pose),
        mountNormal: pt(F.transformVector(row.pose, 0, 0, 1)),
        localBounds: boxJson(lb),
        bounds: boxJson(box),
        positionToleranceMm: service.parameterNumber("positionTolerance"),
        precisionInterfaces: spec.interfaces.length,
        datumFace: datum,
        openings: [for (o in row.openings) o.target],
        holes: [for (h in spec.holes) holeJson(row.pose, h, before)],
        anchorage: materia.casting.InsertAnchorage.InsertAnchorageCodec.record(spec.anchorage),
        anchors: anchorRows
      });
    }
    for (s in steps) {
      var count = 0;
      for (key => file in files) {
        if (file == s.step) {
          final qtyEntry = quantity.get(key);
          if (qtyEntry != null) count = qtyEntry[0];
        }
      }
      s.quantity = count;
    }
    materia.cad.Shape.compound(posed).exportStep('$dir/$kind-casting-with-inserts.step');
    materia.cad.Shape.compound(posedLight).exportStep('$dir/$kind-casting-with-inserts-light.step');

    // Sections of the as-cast body: the six faces (0.5 mm inside) and internal planes.
    final lo = bounds;
    final sections:Array<Any> = [];
    final faceInset = 0.5;
    sections.push(section(asCast, "face-z-max", "z", lo.maxZ - faceInset));
    sections.push(section(asCast, "face-z-min", "z", lo.minZ + faceInset));
    sections.push(section(asCast, "face-y-min", "y", lo.minY + faceInset));
    sections.push(section(asCast, "face-y-max", "y", lo.maxY - faceInset));
    sections.push(section(asCast, "face-x-min", "x", lo.minX + faceInset));
    sections.push(section(asCast, "face-x-max", "x", lo.maxX - faceInset));
    if (kind == "bed") {
      for (z in [150.0, 400.0, 700.0]) sections.push(section(asCast, 'cut-z-$z', "z", z));
      for (y in [0.0, 220.0, 330.0]) sections.push(section(asCast, 'cut-y-$y', "y", y));
      if (tablePosition == null) throw "The bed has no table plate insert";
      sections.push(section(asCast, "cut-x-table", "x", tablePosition[0]));
    } else {
      for (z in [100.0, 250.0]) sections.push(section(asCast, 'cut-z-$z', "z", z));
      for (x in [0.0, 145.0]) sections.push(section(asCast, 'cut-x-$x', "x", x));
      for (y in [-40.0, 90.0]) sections.push(section(asCast, 'cut-y-$y', "y", y));
    }

    final lifting = [for (l in foundation.liftingPoints()) {id: l.id, insertId: l.insertId, holeId: l.holeId}];
    final feet:Array<Any> = [];
    if (kind == "bed") {
      for (f in HobberSkeleton.reference().feet()) {
        feet.push({
          x: f.x,
          y: f.y,
          plate: [MineralCastBed.FOOT_PLATE_WIDTH, MineralCastBed.FOOT_PLATE_WIDTH, MineralCastBed.FOOT_PLATE_THICKNESS]
        });
      }
    }
    final datumScheme = body.foundationDatumScheme();
    final data = {source: "materia manufacturing/machine/haxe/src/machinekit/hobbing/"
      + (kind == "bed" ? "MineralCastBed.hx" : "MineralCastColumn.hx")
      + " (HobberFoundationSizing, FoundationLayout), as FlexsplineHobber installs it",
      units: "mm, kg; casting frame: x/y centred on the body, z = 0 at the cast underside, +z up",
      kind: kind,
      casting: {nominal: dims,
      bounds: boxJson(bounds),
      volumeMm3: volume,
      massKg: mass,
      centreOfMass: {final com = materia.machine.structural.MineralCasting(body.values().copy().setToken("buildStage",
      STAGE)).massProperties().centreOfMass;
    [com.x, com.y, com.z];
    },
      density: physical.density,
      material: byWeight.material,
      youngsModulusPa: physical.youngsModulusPa,
      dampingLossFactor: physical.dampingLossFactor,
      thermalExpansionPerK: physical.thermalExpansionPerK,
      thermalConductivityWPerMK: physical.thermalConductivityWPerMK,
      propertiesAssumed: physical.propertiesAssumed,
      steps: {
        body: '$kind-casting.step',
        withInserts: '$kind-casting-with-inserts.step',
        withInsertsLight: '$kind-casting-with-inserts-light.step'
      },
      datumScheme: datumScheme == null ? null : "declared",
      levellingFootPlates: feet,
      coolantReservedLitres: kind == "bed" ? 7.92 : null},
      cavities: cavities,
      insertRecesses: recesses,
      inserts: inserts,
      insertSteps: steps,
      liftingPoints: lifting,
      sections: sections};
    FileAccess.writeText('$dir/$kind-package.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(data), " "));
    for (p in closers) p.close();
    cache.close();
    println('wrote $dir/$kind: ${mass} kg, ${inserts.length} inserts, ${cavities.length} cavities, ${sections.length} sections');
    // Profiling: MACHINEKIT_MEMO_REPORT=1 prints the sizing time and each build-time memo's hits and misses.
    if (std.process.Environment.variable("MACHINEKIT_MEMO_REPORT") != null) {
      println('sized $kind in ${sized.roundTo(1)} s');
      for (line in materia.machine.cache.Memos.report()) println(line);
    }
  }
}

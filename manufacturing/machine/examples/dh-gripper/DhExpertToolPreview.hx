import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;
import std.text.StringBuilder;

/** Installed-envelope study. Preserves DH exit constraints; Expert flexible lead dimensions are estimates. */
class DhExpertToolPreview {
  static function remove(id:String):Bool return id.contains("electrical-cable")
    || id.contains("cable-end-connector") || id.startsWith("support-") || id.startsWith("return-");
  static function digest(bytes:Bytes):String {
    final hash = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  static function boxFeature(b:materia.cad.parametric.recording.DocumentBuilder,
      x:Float, y:Float, z:Float, w:Float, d:Float, h:Float):materia.cad.parametric.Feature
    return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
  static function box(x:Float, y:Float, z:Float, w:Float, d:Float,
      h:Float):Part return materia.machine.component.PartRecordings.evaluate(b -> boxFeature(b, x, y, z, w, d, h));
  static function sweep(curves:Array<Curve>, start:Vector, tangent:Vector, r:Float):Part {
    final wire = Curve.wire(curves);
    final normal = Math.abs(tangent.z) < 0.9 ? Vector.Z() : Vector.X();
    final profile = Sketch.circle(r, Plane(start, normal, tangent));
    final p = profile.sweep(wire);
    profile.close();
    wire.close();
    for (c in curves) c.close();
    if (!p.valid() || p.solidCount() != 1) throw "Invalid service sweep";
    return p;
  }
  static var fastenerTrials:Array<{id:String, partNumber:String, overlapMm3:Float}> = [];
  static function screwTrial(part:Part, size:String, length:Float, seat:Vector, id:String, ?cable:Shape):Void {
    final screw = materia.machine.standard.SocketHeadCapScrew.metric(size,
      length);
    final raw = screw.geometry();
    final bolt = raw.translated(seat);
    raw.close();
    final common = part.shape.common(bolt.shape);
    var volume = common.subshapeCount(CadKit.ShapeKind.Solid) > 0 ? common.volume() : 0;
    common.close();
    if (cable != null) {
      final hit = cable.common(bolt.shape);
      if (hit.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume += hit.volume();
      hit.close();
    }
    bolt.close();
    fastenerTrials.push({id: id, partNumber: screw.bom.partNumber, overlapMm3: volume});
    if (volume > 0.001) throw 'Fastener access or cable-bore interference at $id';
  }
  static var lastEnd:Vector = Vector.X();
  static var routeMetrics:Array<{id:String, minimumRadiusMm:Float, lengthMm:Float}> = [];
  static function arcLead(id:String, start:Vector, tangent:Vector, end:Vector):Part {
    final u = tangent.normalized();
    final delta = end.subtract(start);
    final h = delta.dot(u);
    final across = delta.subtract(u.scale(h));
    final q = across.length();
    final v = across.normalized();
    final radius = (h * h + q * q) / (2 * q);
    final angle = 2 * Math.atan2(q, h);
    if (radius < 25) throw "Expert planning radius below R25";
    final middle = start.add(u.scale(radius * Math.sin(angle / 2))).add(v.scale(radius * (1 - Math.cos(angle / 2))));
    final curve = Curve.arc(start, middle, end);
    lastEnd = Vector.fromNative(curve.shape.tangentAt(1)).normalized();
    routeMetrics.push({id: id, minimumRadiusMm: radius, lengthMm: radius * angle});
    return sweep([curve], start, u, 3);
  }
  public static function preview():Bytes {
    final cached = DhGripperPreview.directory() + "/build/dual/dual-electric-tool.mtrg";
    routeMetrics = [];
    fastenerTrials = [];
    final original = SceneArtifact.decode(std.process.Environment.arguments().contains("--cached-dual")
      ? std.fs.Files.read(cached).unwrap() : DhDualToolPreview.preview());
    final source = original.assemblyDefinition;
    if (source == null) throw "Missing dual definition";
    final directory = DhGripperPreview.directory() + "/build/expert";
    std.fs.Files.createDirectory(directory).unwrap();
    // Remove superseded generated service STEP files so audits cannot pick up retired brackets.
    for (file in [for (_e in std.fs.Files.list(directory).unwrap()) _e.name]) {
      if (file.endsWith(".step"))
        std.fs.Files.delete(directory + "/" + file).unwrap();
    }
    final model = AssemblyModel("mm");
    final parts:Array<SceneArtifactPart> = [];
    final solids:Array<{id:String, shape:Shape}> = [];
    for (o in source.occurrences) {
      if (!remove(o.id)) model.add(o.id, o.initialPose);
    }
    for (d in source.definitions) {
      if (!remove(d.id)) {
        for (c in d.connectors) {
          if (!remove(c.name)) {
            model.connector(d.id,
              c.name,
              c.frame);
          }
        }
      }
    }
    for (j in source.joints) {
      if (!remove(j.parent) && !remove(j.child)) {
        model.mateOnAxis(j.id,
          j.type,
          {occurrence: j.parent, connector: j.parentConnector},
          {occurrence: j.child, connector: j.childConnector},
          j.axis,
          j.defaultValue,
          j.limits);
      }
    }
    if (source.couplings != null) {
      for (c in source.couplings) {
        model.couple(c.id,
          c.source,
          c.target,
          c.ratio,
          c.offset);
      }
    }
    for (p in original.parts) {
      if (!remove(p.id)) parts.push(p);
    }
    function add(id:String, name:String, p:Part, color:Array<Float>):Void {
      if (!p.valid() || p.solidCount() != 1) throw 'Invalid or disconnected CAD $id';
      p.exportStep(directory + "/" + id + ".step");
      solids.push({id: id, shape: p.shape.cloneShape()});
      parts.push(DhGripperPreview.render(id, name, p.shape, color));
      p.close();
      model.add(id);
      model.connector("adapter", id, AssemblyFrames.identity());
      model.connector(id, "mount", AssemblyFrames.identity());
      model.mate(id + "-fixed", "fixed", "adapter", id, id, "mount");
    }
    final dark = [0.08, 0.09, 0.11];
    final grey = [0.5, 0.55, 0.6];
    // A: turn in +Y instead of down through the wrist. B: original horizontal return.
    final a = Vector(-48, 0, 37);
    final b = Vector(96, 48, 60);
    add("a-electrical-cable",
      "A DH lead: 100 mm exit, R55 horizontal return",
      sweep([
        Curve.line(a, Vector(-148, 0, 37)),
        Curve.arc(Vector(-148, 0, 37), Vector(-203, 55, 37), Vector(-148, 110, 37)),
        Curve.line(Vector(-148, 110, 37), Vector(-108, 110, 37))
      ],
      a,
      Vector(-1, 0, 0),
      3.2),
      dark);
    add("b-electrical-cable",
      "B DH lead: 100 mm exit, R55 horizontal return",
      sweep([
        Curve.line(b, Vector(96, 148, 60)),
        Curve.arc(Vector(96, 148, 60), Vector(41, 203, 60), Vector(-14, 148, 60)),
        Curve.line(Vector(-14, 148, 60), Vector(-14, 108, 60))
      ],
      b,
      Vector.Y(),
      3.2),
      dark);
    // Smooth connector planning envelopes; actual gender, key and seating not verified.
    add("a-service-coupler",
      "A supplier tail / Expert socket estimated mating envelope",
      materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(Vector(-108, 110, 37), Vector.X(), 8,
      0,
      24)),
      grey);
    add("b-service-coupler",
      "B supplier tail / Expert socket estimated mating envelope",
      materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(Vector(-14, 108, 60),
      Vector(0, -1, 0), 8, 0, 24)),
      grey);
    add("expert-splitter",
      "Fairino ICACX1500GSCEXP molded splitter estimated envelope",
      box(-25, 65, 20, 36, 44, 20),
      dark);
    add("expert-branch-a",
      "Expert branch A: analytic circular layout",
      arcLead("branch-a", Vector(-84, 110, 37), Vector.X(), Vector(-30, 87, 30)),
      dark);
    add("expert-branch-b",
      "Expert branch B: analytic circular layout",
      arcLead("branch-b", Vector(-14, 84, 60), Vector(0, -1, 0), Vector(-25, 45, 40)),
      dark);
    add("expert-power-lead",
      "Expert external power: tool-side segment to provisional wrist handoff",
      arcLead("power", Vector(-43, 65, 30), Vector(-1, 0, 0), Vector(-45, -42, 20)),
      dark);
    final signalStart = Vector(-7, 65, 30);
    add("expert-signal-lead",
      "Expert wrist signal: flexible R30/R37.5 outboard route",
      sweep([
        Curve.arc(signalStart, Vector(30.5, 102.5, 30), Vector(-7, 140, 30)),
        Curve.line(Vector(-7, 140, 30), Vector(-90, 140, 30)),
        Curve.arc(Vector(-90, 140, 30),
          Vector(-111.2132034356, 131.2132034356, 30),
          Vector(-120, 110, 30)),
        Curve.line(Vector(-120, 110, 30), Vector(-120, -35, 30)),
        Curve.arc(Vector(-120, -35, 30),
          Vector(-111.2132034356, -56.2132034356, 30),
          Vector(-90, -65, 30)),
        Curve.line(Vector(-90, -65, 30), Vector(-80, -65, 30))
      ],
      signalStart,
      Vector.X(),
      3),
      dark);
    routeMetrics.push({id: "signal", minimumRadiusMm: 30, lengthMm: 83 + 145 + 10 + 67.5 * Math.PI});
    add("expert-wrist-elbow",
      "Expert right-angle wrist plug estimated envelope; mating unresolved",
      materia.machine.component.PartRecordings.evaluate(doc -> doc.unionAll([
        doc.cylinderAlong(Vector(-65, -65, -12), Vector.Z(), 7, 0, 42),
        doc.cylinderAlong(Vector(-80, -65, 30), Vector.X(), 6, 0, 15)
      ])),
      grey);
    // A low shelf on the exposed adapter edge replaces all cable-loop cantilevers.
    // Two recessed M3 screws use matching blind tap drills in the adapter.
    final saddle = materia.machine.component.PartRecordings.evaluate(doc -> {
      final cuts:Array<materia.cad.parametric.Feature> = [boxFeature(doc, -25, 65, 19, 36, 44, 2)];
      for (x in [-47.0, -3.0]) {
        cuts.push(doc.cylinderZ(1.7, 15, 21, x, 44));
        cuts.push(doc.cylinderZ(3, 18, 21, x, 44));
      }
      for (y in [56.0, 76.0]) {
        for (x in [-46.0, -4.0]) cuts.push(boxFeature(doc, x, y, 15, 3, 10, 6));
      }
      doc.cutAll(boxFeature(doc, -25, 65, 16, 52, 54, 4), cuts);
    });
    var splitterShape:Null<Shape> = null;
    for (s in solids) {
      if (s.id == "expert-splitter") splitterShape = s.shape;
    }
    for (x in [-47.0, -3.0]) screwTrial(saddle, "M3", 10, Vector(x, 44, 18), "saddle-M3-" + x, splitterShape);
    add("expert-saddle", "Low splitter saddle: two M3 mounts and reusable strap slots", saddle, [0.65, 0.5, 0.25]);
    // Envelope of a soft 1 mm pad plus two reusable 10 mm straps. No clamp caps.
    add("expert-saddle-pad", "Soft splitter pad, 1 mm planning envelope", box(-25, 65, 19, 36, 44, 1), dark);
    for (y in [56.0, 76.0]) {
      final band =
        materia.machine.component.PartRecordings.evaluate(doc -> doc.subtract(boxFeature(doc, -25, y, 15, 44, 10, 26),
        boxFeature(doc, -25, y, 16, 42, 12, 24)));
      add("expert-strap-" + y.toInt(), "Reusable splitter retention strap: estimated envelope", band, dark);
    }
    final baseDef = model.definition("dh-dual-expert-layout");
    final def:materia.assembly.AssemblyDefinition = {
      schemaVersion: baseDef.schemaVersion,
      id: baseDef.id,
      lengthUnit: baseDef.lengthUnit,
      definitions: [for (d in baseDef.definitions) {
        id: d.id,
        connectors: d.connectors,
        robotFlangeConnector: d.robotFlangeConnector,
        collisionHulls: []
      }],
      occurrences: baseDef.occurrences,
      joints: baseDef.joints,
      couplings: baseDef.couplings,
      assemblies: baseDef.assemblies,
      exposedConnectors: source.exposedConnectors,
      mates: baseDef.mates,
      actuators: baseDef.actuators,
      encoders: baseDef.encoders,
      elasticNetworks: baseDef.elasticNetworks,
      sensors: baseDef.sensors,
      switches: baseDef.switches
    };
    final state = AssemblyState(def);
    state.setJoint("a-" + DhGripperJaws.MASTER, 17);
    state.setJoint("b-" + DhGripperJaws.MASTER, 17);
    final purchases = materia.machine.assembly.MachineAssembly();
    purchases.group("Tool services");
    materia.machine.robotics.DhDualGripperServices.addPurchases(purchases);
    std.fs.Files.writeText(directory + "/service-bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(purchases.billOfMaterials().lines()),
      "  ")).unwrap();
    final bytes = SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: def,
      assemblyState: state.record()
    });
    std.fs.Files.write(directory + "/dual-expert-tool.mtrg", bytes).unwrap();
    final renderRows:Array<{id:String, pose:AssemblyFrame, color:Array<Float>}> = [];
    for (o in def.occurrences) {
      for (p in parts) {
        if (p.id == o.definition) {
          std.fs.Files.write(directory + "/" + o.id + ".vertices", p.vertices).unwrap();
          std.fs.Files.write(directory + "/" + o.id + ".indices", p.indices).unwrap();
          renderRows.push({id: o.id, pose: state.worldPose(o.id), color: [p.red, p.green, p.blue]});
        }
      }
    }
    std.fs.Files.writeText(directory + "/render.json", materia.project.CanonicalJson.write(renderRows)).unwrap();
    // Exact solid checks among new static pieces. Contacts/coupled cable ends are reported, not hidden.
    final checks:Array<{a:String, b:String, distanceMm:Float, overlapMm3:Float, expectedAttachment:Bool}> = [];
    var unexpected = 0;
    for (i in 0...solids.length) {
      for (j in i + 1...solids.length) {
        final x = solids[i];
        final y = solids[j];
        final distance = x.shape.distance(y.shape);
        var volume = 0.0;
        if (distance < 0.01) {
          final common = x.shape.common(y.shape);
          if (common.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = common.volume();
          common.close();
        }
        final attachment = x.id == "expert-splitter" && (y.id == "expert-branch-a" || y.id == "expert-branch-b");
        if (volume > 0.1 && (!attachment || volume > 64)) unexpected++;
        checks.push({a: x.id, b: y.id, distanceMm: distance, overlapMm3: volume, expectedAttachment: attachment});
      }
    }
    std.fs.Files.writeText(directory + "/layout-report.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        sourceSceneSha256: digest(bytes),
        status: "Provisional Expert installed-envelope study; not qualified",
        massBudgetStatus: "New harness and saddle mass not qualified; do not reuse baseline dual-tool payload result",
        removed: [
          "Original downward A return",
          "Old return saddles and deep support scaffolding",
          "Tall carrier, exit supports and screw clamp caps"
        ],
        fastenerTrials: fastenerTrials,
        expertPlanningRadiusTargetMm: 25,
        routeMetrics: routeMetrics,
        dhStraightExitMm: 100,
        dhBendRadiusMm: 55,
        expertCableRadiusVerified: false,
        robotMatingFrameVerified: false,
        externalPowerEndpoint: [-45,
          -42, 20],
        purchasedAdapter: materia.machine.robotics.DhDualGripperServices.adapter().manufacturerPartNumber,
        unexpectedInterferences: unexpected,
        attachmentPolicy: "Only the two branch end disks enter the estimated overmold, limited to 64 mm3 each; all other pairs must remain below 0.1 mm3 overlap",
        checks: checks,
        pending: [
          "Expert cable dimensions, bend radii, pinout and DH mating compatibility",
          "Reusable strap material, retention and saddle strength; two M3x10 mounts are provisional",
          "Wrist OEM seating datum; this elbow is a planning position",
          "External power dress pack across moving joints; no rigid full-arm cable asserted"
        ]
      }),
      "  ")).unwrap();
    for (s in solids) s.shape.close();
    if (unexpected > 0) throw 'Unexpected Expert layout interferences: $unexpected; see layout-report.json';
    println("Expert layout: all new solids valid and connected; no unexpected static service overlap");
    return bytes;
  }
  public static function main():Void {
    preview();
  }
}

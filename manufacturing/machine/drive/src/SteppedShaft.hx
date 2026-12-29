package materia.machine.motion;

import materia.cad.modeling.Axis;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.standard.BearingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.standard.ParallelKey;
import materia.machine.standard.ParallelKeySpec;
import materia.assembly.AssemblyFrames;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;
import std.thread.Once;

/** One constant-diameter length of a stepped shaft, in millimetres. */
typedef ShaftSection = {
  var diameter:Float;
  var length:Float;
}

/** Semantic thread specification for a machined shaft end. Thread flanks are not modelled. */
typedef ShaftThreadEnd = {
  var diameter:Float;
  var pitch:Float;
  var length:Float;
}

/** Detail applied at a section shoulder. The relief diameter is the finished root diameter. */
typedef ShaftShoulderDetail = {
  var z:Float;
  var ?fillet:Float;
  var ?reliefWidth:Float;
  var ?reliefDiameter:Float;
}

/** Optional manufacturing details for a stepped shaft. */
typedef ShaftDetail = {
  var ?inputChamfer:Float;
  var ?outputChamfer:Float;
  var ?inputThread:ShaftThreadEnd;
  var ?outputThread:ShaftThreadEnd;
  var ?shoulders:Array<ShaftShoulderDetail>;
}

/** A keyway cut for `key`, starting at `z0` and running the key's length.
 * Adds a `name` connector at the seat floor, mid-keyway, for mating the key with a fixed joint.
 */
typedef ShaftKeyway = {
  var name:String;
  var z0:Float;
  var key:ParallelKey;
}

/** A full-depth retaining-ring groove from `z0` to `z0 + width`, cut to `diameter`.
 * A `name` connector (axis, groove mid-width) is added when given, for mating a `RetainingRing`.
 */
typedef ShaftGroove = {
  var ?name:String;
  var z0:Float;
  var width:Float;
  var diameter:Float;
}

/** Coaxial cylindrical sections stacked along +Z, producing square shoulders at each diameter
 * change. CAD frame: input end at z=0, output end at z=totalLength.
 * Connectors: `input` (axis, z=0), `output` (shaft, z=totalLength), plus any `namedFaces` (axis,
 * for bearing or collar seats), one connector per named keyway, and one per named groove. Keyways
 * are cut on the shaft's local +Y side, so a `ParallelKey` mated through the keyway's connector
 * sits flush in the slot; groove connectors are axial, for a `RetainingRing`.
 */
class SteppedShaft extends MachineComponent {
  /** It spins about its own +Z, along which it is built. */
  override public function spinAxis():Null<materia.assembly.AssemblyRecord.AssemblyFrame>
    return AssemblyFrames.identity();
  public final sections:Array<ShaftSection>;
  public final totalLength:Float;
  final namedFaces:Array<{name:String, z:Float}>;
  final keyways:Array<ShaftKeyway>;
  final grooves:Array<ShaftGroove>;
  public final detail:ShaftDetail;

  public function new(sections:Array<ShaftSection>,
      ?namedFaces:Array<{name:String, z:Float}>,
      ?keyways:Array<ShaftKeyway>,
      ?grooves:Array<ShaftGroove>,
      ?detail:ShaftDetail) {
    if (sections.length == 0) throw "Stepped shaft needs at least one section";
    for (section in sections) {
      if (!(section.diameter > 0)
        || !(section.length > 0)) {
        throw "Stepped shaft section needs a positive diameter and length";
      }
    }
    var total = 0.0;
    for (section in sections) total += section.length;
    final sizes =
      [for (section in sections) '${Dimension.format(section.diameter)}x${Dimension.format(section.length)}'];
    final resolvedDetail:ShaftDetail = canonicalDetail(detail);
    final resolvedKeyways = keyways?.copy() ?? [];
    final resolvedGrooves = grooves?.copy() ?? [];
    final resolvedFaces = namedFaces?.copy() ?? [];
    resolvedFaces.sort((a, b) -> std.Comparison.compare(materia.project.CanonicalJson.write(a),
      materia.project.CanonicalJson.write(b)));
    resolvedKeyways.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    resolvedGrooves.sort((a, b) -> std.Comparison.compare(materia.project.CanonicalJson.write(a),
      materia.project.CanonicalJson.write(b)));
    super(geometryNumber(sections, resolvedFaces, resolvedKeyways, resolvedGrooves, resolvedDetail),
      "Stepped shaft " + sizes.join(" / ") + detailDescription(resolvedDetail),
      "steel C45");
    this.sections = sections.copy();
    this.namedFaces = resolvedFaces;
    totalLength = total;
    this.detail = resolvedDetail;
    this.keyways = resolvedKeyways;
    this.grooves = resolvedGrooves;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    validateDetail();
    addConnector("input", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("output", Shaft, AssemblyFrames.axial(0, 0, total));
    if (resolvedFaces.length > 0) {
      for (face in resolvedFaces) {
        if (face.z < 0 || face.z > total) throw 'Face "${face.name}" lies outside the shaft';
        addConnector(face.name, Face, AssemblyFrames.axial(0, 0, face.z));
      }
    }
    for (keyway in this.keyways) {
      final end = keyway.z0 + keyway.key.length;
      if (keyway.z0 < 0 || end > total) throw 'Keyway "${keyway.name}" lies outside the shaft';
      if (!withinOneSection(keyway.z0, end)) throw 'Keyway "${keyway.name}" must lie within one shaft section';
      final radius = diameterAt(keyway.z0) / 2;
      if (!(keyway.key.spec.shaftDepth < radius)) throw 'Keyway "${keyway.name}" is deeper than the shaft radius';
      if (!(keyway.key.spec.width < radius)) throw 'Keyway "${keyway.name}" is too wide for the shaft';
      addConnector(keyway.name,
        Face,
        AssemblyFrames.axial(0, radius - keyway.key.spec.shaftDepth, keyway.z0 + keyway.key.length / 2));
    }
    for (groove in this.grooves) {
      if (!(groove.width > 0)) throw "Retaining ring groove needs a positive width";
      if (groove.z0 < 0 || groove.z0 + groove.width > total) throw "Retaining ring groove lies outside the shaft";
      if (!withinOneSection(groove.z0,
        groove.z0 + groove.width)) {
        throw "Retaining ring groove must lie within one shaft section";
      }
      if (!(groove.diameter > 0) || !(groove.diameter
        < diameterAt(groove.z0))) {
        throw "Retaining ring groove diameter must be smaller than the shaft";
      }
      if (groove.name != null) {
        addConnector(groove.name, Axis,
          AssemblyFrames.axial(0, 0, groove.z0 + groove.width / 2));
      }
    }
    final inputThread = resolvedDetail.inputThread, outputThread = resolvedDetail.outputThread;
    if (inputThread != null) addConnector("inputThread", Shaft, AssemblyFrames.axial(0, 0, inputThread.length / 2));
    if (outputThread != null) {
      addConnector("outputThread", Shaft,
        AssemblyFrames.axial(0, 0, total - outputThread.length / 2));
    }
  }

  /** Diameter of the section containing `z`; a boundary belongs to the following section. */
  public function diameterAt(z:Float):Float {
    if (z < 0 || z > totalLength) throw 'Shaft position $z is outside 0..$totalLength';
    var start = 0.0;
    for (i in 0...sections.length) {
      final section = sections[i];
      final end = start + section.length;
      if (z < end || i == sections.length - 1) return section.diameter;
      start = end;
    }
    throw 'Shaft position $z is outside 0..$totalLength';
  }

  /** Finished journal diameter at `z` for a named shaft fit. Allowance is diametral. */
  public function journalDiameterAt(z:Float,
      fit:BearingShaftFit = Slip):Float return diameterAt(z) + BearingFit.shaftAllowance(fit,
    diameterAt(z));

  /** Finished journal diameter at `z` with an explicit diametral allowance. */
  public function journalDiameterAllowance(z:Float, allowance:Float):Float {
    final result = diameterAt(z) + allowance;
    if (!(result > 0) || !Math.isFinite(result)) throw "Shaft journal allowance leaves no shaft diameter";
    return result;
  }

  /** True when no shoulder lies strictly inside z0..z1. */
  function withinOneSection(z0:Float, z1:Float):Bool {
    var boundary = 0.0;
    for (i in 0...sections.length - 1) {
      boundary += sections[i].length;
      if (boundary > z0 + 1e-6 && boundary < z1 - 1e-6) return false;
    }
    return true;
  }

  function validateDetail():Void {
    validateChamfer(optionalFloat(detail.inputChamfer), diameterAt(0), "input");
    validateChamfer(optionalFloat(detail.outputChamfer), diameterAt(totalLength), "output");
    final inputThread = detail.inputThread;
    final outputThread = detail.outputThread;
    if (inputThread != null) validateThread(inputThread, diameterAt(0), sections[0].length, "input");
    if (outputThread != null) {
      validateThread(outputThread,
        diameterAt(totalLength),
        sections[sections.length - 1].length,
        "output");
    }
    final shoulders = detail.shoulders ?? [];
    for (i in 0...shoulders.length) {
      final shoulder = shoulders[i];
      if (shoulderIndex(shoulder.z) < 0) throw 'Shoulder detail z=${shoulder.z} is not a section boundary';
      final prior = diameterAt(shoulder.z - 1e-5);
      final next = diameterAt(shoulder.z + 1e-5);
      final smaller = Math.min(prior, next);
      final stepHeight = Math.abs(prior - next) / 2;
      final fillet = optionalFloat(shoulder.fillet);
      if (shoulder.fillet != null
        && (!(fillet > 0) || fillet >= stepHeight)) {
        throw 'Shoulder fillet at z=${shoulder.z} is too large';
      }
      if (shoulder.fillet != null && shoulder.reliefWidth != null)
        throw 'Shoulder at z=${shoulder.z} takes a root fillet or an undercut, not both';
      if (shoulder.reliefWidth != null) {
        final width = optionalFloat(shoulder.reliefWidth);
        if (!(width > 0) || width >= 2 * Math.min(sectionLengthBefore(shoulder.z),
          sectionLengthAfter(shoulder.z))) {
          throw 'Shoulder relief at z=${shoulder.z} has invalid width';
        }
        final reliefDiameter = optionalFloat(shoulder.reliefDiameter);
        if (shoulder.reliefDiameter == null || !(reliefDiameter > 0)
          || reliefDiameter >= smaller) {
          throw 'Shoulder relief at z=${shoulder.z} has invalid diameter';
        }
      }
      for (j in 0...i) {
        if (Math.abs(shoulders[j].z - shoulder.z)
          < 1e-6) {
          throw 'Duplicate shoulder detail at z=${shoulder.z}';
        }
      }
    }
  }

  function validateChamfer(value:Float, diameter:Float, end:String):Void {
    if (value > 0 && value >= diameter / 2) throw 'Shaft $end chamfer must be positive and smaller than its radius';
    if (value < 0 || !Math.isFinite(value)) throw 'Shaft $end chamfer must be positive';
  }

  function validateThread(thread:ShaftThreadEnd, diameter:Float, sectionLength:Float, end:String):Void {
    if (!(thread.diameter > 0) || thread.diameter >= diameter
      || !Math.isFinite(thread.diameter)) {
      throw 'Shaft $end thread diameter must be below the shaft diameter';
    }
    if (!(thread.pitch > 0) || !Math.isFinite(thread.pitch)) throw 'Shaft $end thread pitch must be positive';
    if (!(thread.length > 0) || thread.length > sectionLength
      || !Math.isFinite(thread.length)) {
      throw 'Shaft $end thread must fit within its end section';
    }
  }

  function shoulderIndex(z:Float):Int {
    var boundary = 0.0;
    for (i in 0...sections.length - 1) {
      boundary += sections[i].length;
      if (Math.abs(boundary - z) < 1e-6) return i;
    }
    return -1;
  }

  function sectionLengthBefore(z:Float):Float return sections[shoulderIndex(z)].length;

  function sectionLengthAfter(z:Float):Float return sections[shoulderIndex(z) + 1].length;

  static function geometryNumber(sections:Array<ShaftSection>, faces:Array<{name:String, z:Float}>,
      keyways:Array<ShaftKeyway>, grooves:Array<ShaftGroove>, detail:ShaftDetail):String {
    function number(value:Null<Float>):String return materia.machine.component.ComponentNumberKey.encode(value ?? 0);
    function thread(value:Null<ShaftThreadEnd>):String return value == null ? "none"
      : [number(value.diameter), number(value.pitch), number(value.length)].join(":");
    final features:Array<String> = [];
    for (face in faces) features.push("face:" + face.name.byteLength() + ":" + face.name + ":" + number(face.z));
    for (entry in keyways) {
      final spec = entry.key.spec;
      features.push("key:" + entry.name.byteLength() + ":" + entry.name + ":" + [
        number(entry.z0),
        number(entry.key.length),
        number(spec.minShaft),
        number(spec.maxShaft),
        number(spec.width),
        number(spec.height),
        number(spec.shaftDepth),
        number(spec.hubDepth)
      ].join(":"));
    }
    for (entry in grooves) {
      features.push("groove:" + (entry.name == null ? "" : entry.name.byteLength() + ":" + entry.name)
        + ":" + [number(entry.z0), number(entry.width), number(entry.diameter)].join(":"));
    }
    if (detail.shoulders != null) {
      for (entry in detail.shoulders) {
        features.push("shoulder:" + [
          number(entry.z),
          number(entry.fillet),
          number(entry.reliefWidth),
          number(entry.reliefDiameter)
        ].join(":"));
      }
    }
    final featured = features.length > 0 || optionalFloat(detail.inputChamfer) != 0
      || optionalFloat(detail.outputChamfer) != 0 || detail.inputThread != null || detail.outputThread != null;
    final readable = "SHAFT-" + [for (section in sections)
      Dimension.format(section.diameter) + "x" + Dimension.format(section.length)].join("-");
    if (!featured && readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH) return readable;
    std.Comparison.sort(features);
    final sectionKeys = [for (section in sections) number(section.diameter) + ":" + number(section.length)];
    final key = materia.project.CanonicalJson.write({
      sections: sectionKeys,
      features: features,
      inputChamfer: number(detail.inputChamfer),
      outputChamfer: number(detail.outputChamfer),
      inputThread: thread(detail.inputThread),
      outputThread: thread(detail.outputThread)
    });
    return materia.machine.component.PartNumbers.geometry("SHAFT", "STEPPED", key);
  }

  static function canonicalDetail(value:Null<ShaftDetail>):ShaftDetail {
    if (value == null) return emptyDetail();
    final shoulders:Array<ShaftShoulderDetail> = value.shoulders == null ? [] : [for (entry in value.shoulders) {
      z: entry.z, fillet: entry.fillet, reliefWidth: entry.reliefWidth, reliefDiameter: entry.reliefDiameter
    }];
    shoulders.sort((a, b) -> std.Comparison.compare(a.z, b.z));
    return {
      inputChamfer: optionalFloat(value.inputChamfer) == 0 ? null : value.inputChamfer,
      outputChamfer: optionalFloat(value.outputChamfer) == 0 ? null : value.outputChamfer,
      inputThread: value.inputThread,
      outputThread: value.outputThread,
      shoulders: shoulders.length == 0 ? null : shoulders
    };
  }

  static function emptyDetail():ShaftDetail return {
    inputChamfer: null,
    outputChamfer: null,
    inputThread: null,
    outputThread: null,
    shoulders: null
  };

  static function optionalFloat(value:Null<Float>):Float return value ?? 0.0;

  static function detailDescription(detail:ShaftDetail):String {
    var result = "";
    if (detail.inputChamfer != null || detail.outputChamfer != null) result += ", chamfered ends";
    if (detail.inputThread != null || detail.outputThread != null) result += ", semantic threaded ends";
    if (detail.shoulders != null && detail.shoulders.length > 0) result += ", detailed shoulders";
    return result;
  }

  public function recipeValues():ComponentValues {
    final keyData = [for (entry in keyways) {
      name: entry.name, z0: entry.z0, key: {
        size: '${Dimension.format(entry.key.spec.width)}x${Dimension.format(entry.key.spec.height)}',
        length: entry.key.length,
        codeOnly: entry.key.codeOnly,
        spec: entry.key.spec
      }
    }];
    return ComponentValues().setToken("sections", materia.project.CanonicalJson.write(sections)).setToken("faces",
      materia.project.CanonicalJson.write(namedFaces)).setToken("keyways",
      materia.project.CanonicalJson.write(keyData)).setToken("grooves",
      materia.project.CanonicalJson.write(grooves)).setToken("shaftDetail",
      materia.project.CanonicalJson.write(detail)).setToken("material",
      materialSpec());
  }

  static function rows(text:String):Array<JsonObject> {
    final parsed = JsonText.parse(text, "SteppedShaft recipe").asList();
    if (parsed == null) throw "Expected JSON array in SteppedShaft recipe";
    return [for (item in parsed) {
      final obj = item.asObject();
      if (obj == null) throw "Expected JSON object in SteppedShaft recipe";
      obj;
    }];
  }
  static function requireNumber(obj:JsonObject, name:String):Float {
    final value = obj.number(name);
    if (value == null) throw 'Expected numeric field "$name" in SteppedShaft recipe';
    return value;
  }
  static function requireString(obj:JsonObject, name:String):String {
    final value = obj.string(name);
    if (value == null) throw 'Expected string field "$name" in SteppedShaft recipe';
    return value;
  }
  /** A field its shape leaves optional: null when it is missing or null, and rejected when it holds something else. */
  static function optionalNumber(obj:JsonObject, name:String):Null<Float>
    return isAbsent(obj, name) ? null : requireNumber(obj, name);
  static function optionalString(obj:JsonObject, name:String):Null<String>
    return isAbsent(obj, name) ? null : requireString(obj, name);
  static function isAbsent(obj:JsonObject, name:String):Bool return switch obj.field(name) {
    case null, Null: true;
    case _: false;
  }
  static function requireObject(obj:JsonObject, name:String):JsonObject {
    final value = obj.object(name);
    if (value == null) throw 'Expected object field "$name" in SteppedShaft recipe';
    return value;
  }

  public static function fromRecipe(values:ComponentValues):SteppedShaft {
    final sections:Array<ShaftSection> = [for (row in rows(values.token("sections"))) {
      diameter: requireNumber(row, "diameter"), length: requireNumber(row, "length")
    }];
    final faces:Array<{name:String, z:Float}> = [for (row in rows(values.token("faces"))) {
      name: requireString(row, "name"), z: requireNumber(row, "z")
    }];
    final rebuilt:Array<ShaftKeyway> = [];
    for (entry in rows(values.token("keyways"))) {
      final keyData = requireObject(entry, "key");
      final specData = requireObject(keyData, "spec");
      final spec:ParallelKeySpec = {
        minShaft: requireNumber(specData, "minShaft"),
        maxShaft: requireNumber(specData, "maxShaft"),
        width: requireNumber(specData, "width"),
        height: requireNumber(specData, "height"),
        shaftDepth: requireNumber(specData, "shaftDepth"),
        hubDepth: requireNumber(specData, "hubDepth")
      };
      final key = keyData.bool("codeOnly") == true
        ? ParallelKey.custom(spec, requireNumber(keyData, "length"))
        : ParallelKey.metric(requireString(keyData, "size"), requireNumber(keyData, "length"));
      rebuilt.push({name: requireString(entry, "name"), z0: requireNumber(entry, "z0"), key: key});
    }
    final grooves:Array<ShaftGroove> = [for (row in rows(values.token("grooves"))) {
      name: optionalString(row, "name"),
      z0: requireNumber(row, "z0"),
      width: requireNumber(row, "width"),
      diameter: requireNumber(row, "diameter")
    }];
    final raw = JsonText.parse(values.token("shaftDetail"), "SteppedShaft shaftDetail").asObject();
    final shouldersRaw = raw?.array("shoulders");
    final shoulders:Null<Array<ShaftShoulderDetail>> = shouldersRaw == null ? null : [for (item in shouldersRaw) {
      final row = item.asObject();
      if (row == null) throw "Expected shoulder object in SteppedShaft recipe";
      {
        z: requireNumber(row, "z"),
        fillet: optionalNumber(row, "fillet"),
        reliefWidth: optionalNumber(row, "reliefWidth"),
        reliefDiameter: optionalNumber(row, "reliefDiameter")
      };
    }];
    final inputRaw = raw?.object("inputThread");
    final outputRaw = raw?.object("outputThread");
    final inputThread:Null<ShaftThreadEnd> = inputRaw == null ? null : {
      diameter: requireNumber(inputRaw, "diameter"),
      pitch: requireNumber(inputRaw, "pitch"),
      length: requireNumber(inputRaw, "length")
    };
    final outputThread:Null<ShaftThreadEnd> = outputRaw == null ? null : {
      diameter: requireNumber(outputRaw, "diameter"),
      pitch: requireNumber(outputRaw, "pitch"),
      length: requireNumber(outputRaw, "length")
    };
    final detail:ShaftDetail = {
      inputChamfer: raw?.number("inputChamfer"),
      outputChamfer: raw?.number("outputChamfer"),
      inputThread: inputThread,
      outputThread: outputThread,
      shoulders: shoulders
    };
    return SteppedShaft(sections, faces, rebuilt, grooves, detail);
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.stepped-shaft",
      [
        ComponentRecipeSupport.text("sections", '[{"diameter":10,"length":100}]'),
        ComponentRecipeSupport.text("faces", "[]"),
        ComponentRecipeSupport.text("keyways", "[]"),
        ComponentRecipeSupport.text("grooves", "[]"),
        ComponentRecipeSupport.text("shaftDetail", "{}")
      ],
      v -> SteppedShaft.fromRecipe(v),
      true).numbered(v -> fromRecipe(v).designation).procured(_ -> Make("turning and CNC machining")));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(SteppedShaft) ? recipeType() : null;

  override public function values():ComponentValues return recipeValues().setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /**
   * The shaft turned from one half-section about its axis: each section, thread, groove and shoulder undercut is a named edge,
   * so its face is `side(<section>:e.<name>)` (`DocumentBuilder.sweptFace`) whatever else the shaft has. Threads are marked on
   * their faces, and keyways are milled into the turned shaft. The envelope is the plain stepped sections.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final turned = halfSection(detail != Envelope).turned(b);
    if (detail == Envelope) return b.label(turned, "Turned shaft");
    var finished:materia.cad.parametric.Feature = b.label(turned, "Turned shaft");
    final input = this.detail.inputThread;
    final output = this.detail.outputThread;
    if (input != null) {
      finished = b.label(b.thread(finished,
        materia.cad.parametric.recording.DocumentBuilder.sweptFace(turned, "input-thread"),
        threadSpec(input), AxisMinimum, input.length), "Input thread");
    }
    if (output != null) {
      finished = b.label(b.thread(finished,
        materia.cad.parametric.recording.DocumentBuilder.sweptFace(turned, "output-thread"),
        threadSpec(output), AxisMaximum, output.length), "Output thread");
    }
    if (keyways.length == 0) return finished;
    final tools:Array<materia.cad.parametric.Feature> = [for (keyway in keyways) {
      final radius = diameterAt(keyway.z0) / 2;
      final spec = keyway.key.spec;
      b.boxBetween(-spec.width / 2, spec.width / 2, radius - spec.shaftDepth, radius + spec.shaftDepth, keyway.z0,
        keyway.z0 + keyway.key.length);
    }];
    return b.label(b.cutAll(finished, tools, [for (keyway in keyways) 'keyway ${keyway.name}']), "Keyways");
  }

  static function threadSpec(thread:ShaftThreadEnd):materia.cad.threads.ThreadSpec
    return materia.cad.threads.ThreadSpec('M${Dimension.format(thread.diameter)}x${Dimension.format(thread.pitch)}',
      thread.diameter, thread.pitch);

  /**
   * The shaft's outline in (radius, z) from the input end round to the output end and back along the axis. Sections are
   * `section-<k>`, the steps between them `shoulder-<k>` (with a `fillet-<k>` at the root), and a thread, groove or shoulder
   * undercut cut into a section is its own edge between `<name>.start` and `<name>.end` steps; a section a groove divides
   * continues as `section-<k>.2`. Without `detailed`, only the sections.
   */
  function halfSection(detailed:Bool):materia.cad.parametric.recording.Outline {
    var pieces:Array<{z0:Float, z1:Float, r:Float, name:String, cut:Bool}> = [];
    var z = 0.0;
    for (k => section in sections) {
      pieces.push({z0: z, z1: z + section.length, r: section.diameter / 2, name: 'section-${k + 1}', cut: false});
      z += section.length;
    }
    final shoulders = this.detail.shoulders == null || !detailed ? [] : this.detail.shoulders;
    if (detailed) {
      final cuts:Array<{z0:Float, z1:Float, r:Float, name:String}> = [];
      final input = this.detail.inputThread;
      final output = this.detail.outputThread;
      if (input != null) cuts.push({z0: 0, z1: input.length, r: input.diameter / 2, name: "input-thread"});
      if (output != null) {
        cuts.push({
          z0: totalLength - output.length,
          z1: totalLength,
          r: output.diameter / 2,
          name: "output-thread"
        });
      }
      for (k => groove in grooves) {
        cuts.push({
          z0: groove.z0,
          z1: groove.z0 + groove.width,
          r: groove.diameter / 2,
          name: groove.name == null ? 'groove-${k + 1}' : 'groove-${groove.name}'
        });
      }
      for (shoulder in shoulders) {
        if (optionalFloat(shoulder.reliefWidth) > 0) {
          final width = optionalFloat(shoulder.reliefWidth);
          final diameter = optionalFloat(shoulder.reliefDiameter);
          cuts.push({
            z0: shoulder.z - width / 2,
            z1: shoulder.z + width / 2,
            r: diameter / 2,
            name: 'undercut-${shoulderIndex(shoulder.z) + 1}'
          });
        }
      }
      for (cut in cuts) {
        final next:Array<{z0:Float, z1:Float, r:Float, name:String, cut:Bool}> = [];
        var placed = false;
        for (piece in pieces) {
          if (piece.z1 <= cut.z0 + 1e-9 || piece.z0 >= cut.z1 - 1e-9) {
            next.push(piece);
            continue;
          }
          if (piece.z0 < cut.z0 - 1e-9) {
            next.push({
              z0: piece.z0,
              z1: cut.z0,
              r: piece.r,
              name: piece.name,
              cut: piece.cut
            });
          }
          if (!placed) next.push({z0: cut.z0, z1: cut.z1, r: cut.r, name: cut.name, cut: true});
          placed = true;
          if (piece.z1 > cut.z1 + 1e-9) {
            next.push({
              z0: cut.z1,
              z1: piece.z1,
              r: piece.r,
              name: piece.name,
              cut: piece.cut
            });
          }
        }
        pieces = next;
      }
      // A section that a cut divides keeps its name on its first piece; the rest are numbered on.
      final seen:Map<String, Int> = Map();
      for (i in 0...pieces.length) {
        final piece = pieces[i];
        final before:Int = seen.exists(piece.name) ? seen.get(piece.name) : 0;
        final count = before + 1;
        seen.set(piece.name, count);
        if (count > 1) {
          pieces[i] = {
            z0: piece.z0,
            z1: piece.z1,
            r: piece.r,
            name: piece.name + "." + count,
            cut: piece.cut
          };
        }
      }
    }
    final inputChamfer = detailed ? optionalFloat(this.detail.inputChamfer) : 0;
    final outputChamfer = detailed ? optionalFloat(this.detail.outputChamfer) : 0;
    final first = pieces[0];
    final last = pieces[pieces.length - 1];
    if (inputChamfer >= first.z1 - first.z0
      || inputChamfer >= first.r) {
      throw "Shaft input chamfer is longer than its end";
    }
    if (outputChamfer >= last.z1 - last.z0
      || outputChamfer >= last.r) {
      throw "Shaft output chamfer is longer than its end";
    }
    final outline = materia.cad.parametric.recording.Outline(0, 0).to("input-end", first.r - inputChamfer, 0);
    if (inputChamfer > 0) outline.to("input-chamfer", first.r, inputChamfer);
    for (i in 0...pieces.length) {
      final piece = pieces[i];
      outline.to(piece.name, piece.r, i == pieces.length - 1 ? totalLength - outputChamfer : piece.z1);
      if (i == pieces.length - 1) break;
      final after = pieces[i + 1];
      final step = if (after.cut) after.name + ".start" else if (piece.cut) piece.name
        + ".end" else 'shoulder-${shoulderIndex(piece.z1) + 1}';
      var fillet = 0.0;
      if (!piece.cut && !after.cut) {
        for (shoulder in shoulders) {
          if (Math.abs(shoulder.z - piece.z1) < 1e-6) {
            fillet =
              optionalFloat(shoulder.fillet);
          }
        }
      }
      final round = 'fillet-${shoulderIndex(piece.z1) + 1}';
      if (fillet > 0 && piece.r < after.r) outline.round(round, fillet);
      outline.to(step, after.r, piece.z1);
      if (fillet > 0 && piece.r > after.r) outline.round(round, fillet);
    }
    if (outputChamfer > 0) outline.to("output-chamfer", last.r - outputChamfer, totalLength);
    return outline.to("output-end", 0, totalLength).close("axis");
  }
}

package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetFlange;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.edit.DimensionInput;

/** Optional creation callback and edge-frame context for a new `SheetFlangeDraft`. */
typedef SheetFlangeDraftOptions = {
  ?create:(Float, Float, Float) -> Result<String, String>,
  ?sourceId:String,
  ?wall:Int,
  ?edgeId:String,
  ?edgeMidpointMm:Vector,
  ?wallNormal:Vector,
  ?edgeOutward:Vector,
  ?edgeTangent:Vector,
  ?lengthMm:Float,
  ?angleDeg:Float,
  ?radiusMm:Float,
  ?flipped:Bool
}

/**
 * Interactive live draft for a `.part.hxon` `block "sheetFlange"` feature.
 * Drives flange `length` (mm), bend `angle` (deg, default `90deg`), inner bend `radius`, and
 * bend direction flip (`+angle` <-> `-angle`) cleanly via `HxonDocument`.
 */
class SheetFlangeDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final kind:String = "sheetFlange";
  public final sourceId:String;
  public final wall:Int;
  public final edgeId:String;
  public final edgeMidpointMm:Vector;
  public final wallNormal:Vector;
  public final edgeOutward:Vector;
  public final edgeTangent:Vector;
  public var lengthText:String;
  public var angleText:String;
  public var radiusText:String;
  public var flipped:Bool;
  public final lengthEditable:Bool;
  public final angleEditable:Bool;
  public final radiusEditable:Bool;
  final radiusFieldKey:String;
  final originalLengthText:String;
  final originalAngleDeg:Float;
  final originalRadiusText:String;
  final originalFlipped:Bool;
  final create:Null<(Float, Float, Float) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?options:SheetFlangeDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    final createFn = options?.create;
    this.create = createFn;
    final block = doc.blockById(id);

    if (createFn != null) {
      sourceId = options?.sourceId ?? "";
      wall = options?.wall ?? 1;
      edgeId = options?.edgeId ?? "";
      edgeMidpointMm = options?.edgeMidpointMm ?? Vector();
      wallNormal = (options?.wallNormal ?? Vector.Z()).normalized();
      edgeOutward = (options?.edgeOutward ?? Vector.X()).normalized();
      edgeTangent = (options?.edgeTangent ?? Vector.Y()).normalized();
      final initLen = (options?.lengthMm ?? 25.0).roundTo(3);
      final rawAngle = options?.angleDeg ?? 90.0;
      final initFlipped = options?.flipped ?? (rawAngle < 0.0);
      final initAbsAngle = Math.abs(rawAngle).roundTo(3);
      final initRad = (options?.radiusMm ?? 2.0).roundTo(3);
      final lenStr = initLen + " mm";
      final radStr = initRad + " mm";
      radiusFieldKey = "radius";
      originalLengthText = lenStr;
      originalAngleDeg = initAbsAngle;
      originalRadiusText = radStr;
      originalFlipped = initFlipped;
      lengthText = lenStr;
      angleText = initAbsAngle + " deg";
      radiusText = radStr;
      flipped = initFlipped;
      lengthEditable = true;
      angleEditable = true;
      radiusEditable = true;
    } else {
      final data = findHxonFlange(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the sheet flange first");
      sourceId = data.source;
      wall = data.wall;
      edgeId = data.edge_id;
      edgeMidpointMm = options?.edgeMidpointMm ?? Vector();
      wallNormal = (options?.wallNormal ?? Vector.Z()).normalized();
      edgeOutward = (options?.edgeOutward ?? Vector.X()).normalized();
      edgeTangent = (options?.edgeTangent ?? Vector.Y()).normalized();

      final radKey = block.field("bend_radius") != null ? "bend_radius" : "radius";
      radiusFieldKey = radKey;
      final rawSignedDeg = data.angle.value * (180.0 / Math.PI);
      final initFlipped = rawSignedDeg < 0.0;
      final initAbsDeg = Math.abs(rawSignedDeg).roundTo(3);
      final initRad = if (data.radius != null) data.radius.value
        else if (data.bend_radius != null) data.bend_radius.value
        else 2.0;

      final lenStr = data.length.value.roundTo(3) + " mm";
      final radStr = initRad.roundTo(3) + " mm";
      originalLengthText = lenStr;
      originalAngleDeg = initAbsDeg;
      originalRadiusText = radStr;
      originalFlipped = initFlipped;
      lengthText = lenStr;
      angleText = initAbsDeg + " deg";
      radiusText = radStr;
      flipped = initFlipped;

      lengthEditable = block.field("length") == null || session.inspectorRow(id, "length")?.isEditableLiteral == true;
      angleEditable = block.field("angle") == null || session.inspectorRow(id, "angle")?.isEditableLiteral == true;
      radiusEditable = block.field(radKey) == null
        || session.inspectorRow(id, radKey)?.isEditableLiteral == true;
    }
  }

  public function setInput(lengthText:String, angleText:String, flipped:Bool = false):Void {
    this.lengthText = lengthText;
    this.angleText = angleText;
    this.flipped = flipped;
  }

  public function flipDirection():Void {
    flipped = !flipped;
  }

  public function lengthMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(lengthText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0 ? parsed.canonical : 25.0;
  }

  public function angleDeg():Float {
    final parsed = DimensionInput.parse(angleText, ParameterKind.Angle, "mm");
    final deg = parsed.ok && Math.isFinite(parsed.canonical) ? Math.abs(parsed.canonical * 180.0 / Math.PI) : 90.0;
    return deg > 1e-6 ? deg : 90.0;
  }

  public function signedAngleDeg():Float {
    final parsed = DimensionInput.parse(angleText, ParameterKind.Angle, "mm");
    if (!parsed.ok || !Math.isFinite(parsed.canonical)) return flipped ? -90.0 : 90.0;
    final deg = parsed.canonical * 180.0 / Math.PI;
    if (deg < 0.0) return deg;
    return flipped ? -deg : deg;
  }

  public function radiusMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(radiusText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0 ? parsed.canonical : 2.0;
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final unit = doc.part.length_unit;
    if (!lengthEditable && lengthText != originalLengthText) return Err("Edit the driving length expression in HXON");
    if (!radiusEditable && radiusText != originalRadiusText) return Err("Edit the driving radius expression in HXON");

    final parsedLen = DimensionInput.parse(lengthText, ParameterKind.Length, unit);
    if (!parsedLen.ok || parsedLen.name != null || !Math.isFinite(parsedLen.canonical) || parsedLen.canonical <= 0.0) {
      return Err("Enter a positive flange length");
    }
    final parsedAng = DimensionInput.parse(angleText, ParameterKind.Angle, unit);
    if (!parsedAng.ok || parsedAng.name != null || !Math.isFinite(parsedAng.canonical)) {
      return Err("Enter a valid bend angle");
    }
    final rawDeg = parsedAng.canonical * 180.0 / Math.PI;
    final signedDeg = if (rawDeg < 0.0) rawDeg else if (flipped) -rawDeg else rawDeg;
    if (Math.abs(signedDeg) <= 1e-3 || Math.abs(signedDeg) > 180.0 + 1e-6) {
      return Err("Bend angle must be between 1° and 180°");
    }
    final origSigned = originalFlipped ? -originalAngleDeg : originalAngleDeg;
    if (!angleEditable && Math.abs(signedDeg - origSigned) > 1e-4) {
      return Err("Edit the driving angle expression in HXON");
    }
    final parsedRad = DimensionInput.parse(radiusText, ParameterKind.Length, unit);
    if (!parsedRad.ok || parsedRad.name != null || !Math.isFinite(parsedRad.canonical) || parsedRad.canonical <= 0.0) {
      return Err("Enter a positive bend radius");
    }

    final insert = create;
    if (insert != null) return insert(parsedLen.canonical, signedDeg.roundTo(4), parsedRad.canonical);

    var next = doc.hxon;
    if (lengthText != originalLengthText) next = try next.setField(id, "length", parsedLen.canonical + "mm");
    if (Math.abs(signedDeg - origSigned) > 1e-4) next = try next.setField(id, "angle", signedDeg.roundTo(4) + "deg");
    if (radiusText != originalRadiusText) next = try next.setField(id, radiusFieldKey, parsedRad.canonical + "mm");
    return Ok(next.source);
  }

  static function findHxonFlange(doc:DocumentHxon, id:String):Null<HxonPartSheetFlange> {
    for (f in doc.part.sheetFlange) {
      if (f.header.id == id) return f;
    }
    for (body in doc.part.body) {
      for (f in body.sheetFlange) {
        if (f.header.id == id) return f;
      }
    }
    return null;
  }
}

package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartThread;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.edit.DimensionInput;
import std.collections.ReadonlyArray;
import std.json.Json;

/** ISO 261 / 724 coarse metric thread entry inferred from cylindrical/conical face diameter. */
typedef IsoMetricThread = {
  final nominal:Float;
  final pitch:Float;
  final designation:String;
}

/** Optional creation callback and cylinder geometry context for a new `PartThreadDraft`. */
typedef PartThreadDraftOptions = {
  ?create:(String) -> Result<String, String>,
  ?targetId:String,
  ?originMm:Vector,
  ?axis:Vector,
  ?diameterMm:Float,
  ?pitchMm:Float,
  ?lengthMm:Float,
  ?side:String,
  ?cosmetic:Bool
}

/**
 * Interactive live draft for a `.part.hxon` `block "thread"` feature.
 * Auto-infers ISO metric coarse pitch (`M3`..`M24`) from cylindrical face diameter and edits
 * `diameter`, `pitch`, `length`, `side`, and `cosmetic` cleanly via `HxonDocument`.
 */
class PartThreadDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  /** Standard ISO metric coarse thread series (`M3`..`M24`). */
  public static final ISO_COARSE_TABLE:ReadonlyArray<IsoMetricThread> = [
    {nominal: 3.0, pitch: 0.5, designation: "M3×0.5"},
    {nominal: 4.0, pitch: 0.7, designation: "M4×0.7"},
    {nominal: 5.0, pitch: 0.8, designation: "M5×0.8"},
    {nominal: 6.0, pitch: 1.0, designation: "M6×1.0"},
    {nominal: 8.0, pitch: 1.25, designation: "M8×1.25"},
    {nominal: 10.0, pitch: 1.5, designation: "M10×1.5"},
    {nominal: 12.0, pitch: 1.75, designation: "M12×1.75"},
    {nominal: 14.0, pitch: 2.0, designation: "M14×2.0"},
    {nominal: 16.0, pitch: 2.0, designation: "M16×2.0"},
    {nominal: 18.0, pitch: 2.5, designation: "M18×2.5"},
    {nominal: 20.0, pitch: 2.5, designation: "M20×2.5"},
    {nominal: 22.0, pitch: 2.5, designation: "M22×2.5"},
    {nominal: 24.0, pitch: 3.0, designation: "M24×3.0"}
  ];

  /** Infer the closest ISO metric coarse thread (`M3`..`M24`) for a picked cylinder diameter in mm. */
  public static function inferIsoMetric(diameterMm:Float, isInternal:Bool = false):IsoMetricThread {
    if (!Math.isFinite(diameterMm) || diameterMm <= 0.0) return ISO_COARSE_TABLE[4]; // M8×1.25 fallback
    // 1. Direct nominal match (e.g. Ø8mm shaft or bore -> M8×1.25).
    for (entry in ISO_COARSE_TABLE) {
      if (Math.abs(diameterMm - entry.nominal) <= 0.35) return entry;
    }
    // 2. Tap-drill match for internal bores (nominal - pitch, e.g. Ø6.8mm -> M8×1.25).
    if (isInternal) {
      for (entry in ISO_COARSE_TABLE) {
        final tapDrill = entry.nominal - entry.pitch;
        if (Math.abs(diameterMm - tapDrill) <= 0.3) return entry;
      }
    }
    // 3. Nearest table entry within standard M3..M24 range.
    if (diameterMm >= 2.5 && diameterMm <= 25.5) {
      var best = ISO_COARSE_TABLE[0];
      var bestDiff = Math.abs(diameterMm - best.nominal);
      for (entry in ISO_COARSE_TABLE) {
        final diff = Math.abs(diameterMm - entry.nominal);
        if (diff < bestDiff) {
          best = entry;
          bestDiff = diff;
        }
      }
      return best;
    }
    final nom = diameterMm.roundTo(2);
    final pitch = Math.max(0.4, (diameterMm * 0.15).roundTo(2));
    return {nominal: nom, pitch: pitch, designation: 'M$nom×$pitch'};
  }

  public final kind:String = "thread";
  public final targetId:String;
  public final originMm:Vector;
  public final axis:Vector;
  public var diameterText:String;
  public var pitchText:String;
  public var lengthText:String;
  public var side:String;
  public var cosmetic:Bool;
  public final diameterEditable:Bool;
  public final pitchEditable:Bool;
  public final lengthEditable:Bool;
  public final sideEditable:Bool;
  public final cosmeticEditable:Bool;
  final diameterFieldKey:String;
  final originalDiameterText:String;
  final originalPitchText:String;
  final originalLengthText:String;
  final originalSide:String;
  final originalCosmetic:Bool;
  final create:Null<(String) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?options:PartThreadDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    final createFn = options?.create;
    this.create = createFn;
    final block = doc.blockById(id);

    if (createFn != null) {
      targetId = options?.targetId ?? "";
      originMm = options?.originMm ?? Vector();
      axis = (options?.axis ?? Vector.Z()).normalized();
      final initDia = (options?.diameterMm ?? 8.0).roundTo(3);
      final initSide = options?.side == "internal" ? "internal" : "external";
      final initPitch = (options?.pitchMm ?? inferIsoMetric(initDia, initSide == "internal").pitch).roundTo(3);
      final initLen = (options?.lengthMm ?? 10.0).roundTo(3);
      final initCosmetic = options?.cosmetic ?? false;
      final diaStr = initDia + " mm";
      final pitchStr = initPitch + " mm";
      final lenStr = initLen + " mm";
      diameterFieldKey = "diameter";
      originalDiameterText = diaStr;
      originalPitchText = pitchStr;
      originalLengthText = lenStr;
      originalSide = initSide;
      originalCosmetic = initCosmetic;
      diameterText = diaStr;
      pitchText = pitchStr;
      lengthText = lenStr;
      side = initSide;
      cosmetic = initCosmetic;
      diameterEditable = true;
      pitchEditable = true;
      lengthEditable = true;
      sideEditable = true;
      cosmeticEditable = true;
    } else {
      final data = findHxonThread(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the thread feature first");
      targetId = data.target;
      originMm = Vector(data.origin_x.value, data.origin_y.value, data.origin_z.value);
      axis = data.axis.length == 3 ? Vector(data.axis[0], data.axis[1], data.axis[2]).normalized() : Vector.Z();

      final diaKey = if (block.field("diameter") != null) "diameter"
        else if (block.field("major_diameter") != null) "major_diameter"
        else if (block.field("nominal_diameter") != null) "nominal_diameter"
        else "diameter";
      diameterFieldKey = diaKey;
      final resolvedDia = if (data.diameter != null) data.diameter.value
        else if (data.major_diameter != null) data.major_diameter.value
        else if (data.nominal_diameter != null) data.nominal_diameter.value
        else 8.0;
      final resolvedSide = data.is_internal == true || data.side.trim().toLowerCase() == "internal"
        ? "internal" : "external";

      final diaStr = resolvedDia.roundTo(3) + " mm";
      final pitchStr = data.pitch.value.roundTo(3) + " mm";
      final lenStr = data.length.value.roundTo(3) + " mm";
      originalDiameterText = diaStr;
      originalPitchText = pitchStr;
      originalLengthText = lenStr;
      originalSide = resolvedSide;
      originalCosmetic = data.cosmetic;
      diameterText = diaStr;
      pitchText = pitchStr;
      lengthText = lenStr;
      side = resolvedSide;
      cosmetic = data.cosmetic;

      diameterEditable = block.field(diaKey) == null
        || session.inspectorRow(id, diaKey)?.isEditableLiteral == true;
      pitchEditable = block.field("pitch") == null || session.inspectorRow(id, "pitch")?.isEditableLiteral == true;
      lengthEditable = block.field("length") == null || session.inspectorRow(id, "length")?.isEditableLiteral == true;
      final sideField = block.field("side");
      sideEditable = sideField == null || sideField.expression.match(Text(_));
      final cosField = block.field("cosmetic");
      cosmeticEditable = cosField == null || cosField.expression.match(Boolean(_));
    }
  }

  public function setInput(lengthText:String, ?diameterText:String, ?pitchText:String, ?side:String,
      ?cosmetic:Bool):Void {
    this.lengthText = lengthText;
    if (diameterText != null) this.diameterText = diameterText;
    if (pitchText != null) this.pitchText = pitchText;
    if (side != null) this.side = side;
    if (cosmetic != null) this.cosmetic = cosmetic;
  }

  public function lengthMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(lengthText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0 ? parsed.canonical : 10.0;
  }

  public function diameterMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(diameterText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0 ? parsed.canonical : 8.0;
  }

  public function pitchMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(pitchText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0 ? parsed.canonical : 1.25;
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (side != "external" && side != "internal") return Err('Thread side must be "external" or "internal"');
    if (!sideEditable && side != originalSide) return Err("Edit the driving side expression in HXON");
    if (!cosmeticEditable && cosmetic != originalCosmetic) return Err("Edit the driving cosmetic expression in HXON");
    if (!diameterEditable && diameterText != originalDiameterText)
      return Err("Edit the driving diameter expression in HXON");
    if (!pitchEditable && pitchText != originalPitchText) return Err("Edit the driving pitch expression in HXON");
    if (!lengthEditable && lengthText != originalLengthText) return Err("Edit the driving length expression in HXON");

    final unit = doc.part.length_unit;
    final parsedDia = DimensionInput.parse(diameterText, ParameterKind.Length, unit);
    if (!parsedDia.ok || parsedDia.name != null || !Math.isFinite(parsedDia.canonical) || parsedDia.canonical <= 0.0) {
      return Err("Enter a positive thread diameter");
    }
    final parsedPitch = DimensionInput.parse(pitchText, ParameterKind.Length, unit);
    if (!parsedPitch.ok || parsedPitch.name != null || !Math.isFinite(parsedPitch.canonical)
      || parsedPitch.canonical <= 0.0) {
      return Err("Enter a positive thread pitch");
    }
    final parsedLen = DimensionInput.parse(lengthText, ParameterKind.Length, unit);
    if (!parsedLen.ok || parsedLen.name != null || !Math.isFinite(parsedLen.canonical) || parsedLen.canonical <= 0.0) {
      return Err("Enter a positive thread length");
    }

    final insert = create;
    if (insert != null) {
      final fields = [
        'diameter = ${parsedDia.canonical}mm',
        'pitch = ${parsedPitch.canonical}mm',
        'length = ${parsedLen.canonical}mm',
        'side = "$side"',
        'cosmetic = ${cosmetic ? "true" : "false"}'
      ];
      return insert(fields.join(" "));
    }

    var next = doc.hxon;
    if (diameterText != originalDiameterText)
      next = try next.setField(id, diameterFieldKey, parsedDia.canonical + "mm");
    if (pitchText != originalPitchText) next = try next.setField(id, "pitch", parsedPitch.canonical + "mm");
    if (lengthText != originalLengthText) next = try next.setField(id, "length", parsedLen.canonical + "mm");
    if (side != originalSide) next = try next.setField(id, "side", Json.print(Text(side)));
    if (cosmetic != originalCosmetic) next = try next.setField(id, "cosmetic", cosmetic ? "true" : "false");
    return Ok(next.source);
  }

  static function findHxonThread(doc:DocumentHxon, id:String):Null<HxonPartThread> {
    for (t in doc.part.thread) {
      if (t.header.id == id) return t;
    }
    for (body in doc.part.body) {
      for (t in body.thread) {
        if (t.header.id == id) return t;
      }
    }
    return null;
  }
}

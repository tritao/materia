package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSplit;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.features.SplitFeature;
import materia.cad.sketch.edit.DimensionInput;
import std.json.Json;

/** Optional creation callback and geometric context for a new `PartSplitDraft`. */
typedef PartSplitDraftOptions = {
  ?create:(Float, String) -> Result<String, String>,
  ?targetId:String,
  ?planeRef:String,
  ?baseOriginMm:Vector,
  ?normal:Vector,
  ?initialOffsetMm:Float,
  ?initialKeep:String
}

/**
 * Interactive live draft for a `.part.hxon` `block "split"` feature.
 * Edits plane `offset` (mm, signed) and `keep` (`"positive"` | `"negative"`) losslessly via `HxonDocument`.
 */
class PartSplitDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final kind:String = "split";
  public final targetId:String;
  public final planeRef:Null<String>;
  public final baseOriginMm:Vector;
  public final normal:Vector;
  public var offsetText:String;
  public var keep:String;
  public final offsetEditable:Bool;
  public final keepEditable:Bool;
  final originalOffsetText:String;
  final originalKeep:String;
  final create:Null<(Float, String) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?options:PartSplitDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    final createFn = options?.create;
    this.create = createFn;
    final mm = doc.document.metresPerUnit * 1000.0;
    final block = doc.blockById(id);

    if (createFn != null) {
      targetId = options?.targetId ?? "";
      planeRef = options?.planeRef;
      baseOriginMm = options?.baseOriginMm ?? Vector();
      normal = (options?.normal ?? Vector.Z()).normalized();
      final initOffText = (options?.initialOffsetMm ?? 0.0).roundTo(3) + " mm";
      final initKeep = options?.initialKeep ?? "positive";
      originalOffsetText = initOffText;
      originalKeep = initKeep;
      offsetText = initOffText;
      keep = initKeep;
      offsetEditable = true;
      keepEditable = true;
    } else {
      final splitData = findHxonSplit(doc, id);
      final feature = doc.featureByBlockId(id) as? SplitFeature;
      if (block == null || (splitData == null && feature == null)) {
        throw Exception("Assign a persistent ID to the split feature first");
      }

      targetId = splitData?.target ?? "";
      final resolvedPlaneRef = splitData?.plane;
      planeRef = resolvedPlaneRef;
      final rawOffsetMm = splitData != null ? splitData.offset.value : 0.0;
      final resolvedKeep = if (splitData != null) {
        splitData.keep.trim().toLowerCase() == "negative" ? "negative" : "positive";
      } else if (feature != null && feature.keepNegative) {
        "negative";
      } else {
        "positive";
      };

      final splitOrigin = splitData?.origin;
      if (resolvedPlaneRef != null) {
        final dp = doc.datumPlane(resolvedPlaneRef);
        baseOriginMm = dp != null ? dp.origin.scale(mm) : Vector();
        normal = if (dp != null) dp.normal.normalized() else if (feature != null) feature.planeNormal else Vector.Z();
      } else if (splitData != null && splitOrigin != null && splitOrigin.length == 3) {
        baseOriginMm = Vector(splitOrigin[0], splitOrigin[1], splitOrigin[2]);
        normal = if (splitData.normal.length == 3) {
          Vector(splitData.normal[0], splitData.normal[1], splitData.normal[2]).normalized();
        } else if (feature != null) {
          feature.planeNormal;
        } else {
          Vector.Z();
        };
      } else if (feature != null) {
        final featNormal = feature.planeNormal.normalized();
        normal = featNormal;
        baseOriginMm = feature.planeOrigin.scale(mm).subtract(featNormal.scale(rawOffsetMm));
      } else {
        baseOriginMm = Vector();
        normal = Vector.Z();
      }

      final initOffText = rawOffsetMm.roundTo(3) + " mm";
      originalOffsetText = initOffText;
      originalKeep = resolvedKeep;
      offsetText = initOffText;
      keep = resolvedKeep;
      offsetEditable = block.field("offset") == null || session.inspectorRow(id, "offset")?.isEditableLiteral == true;
      final keepField = block.field("keep");
      keepEditable = keepField == null || keepField.expression.match(Text(_));
    }
  }

  public function setInput(offsetText:String, keep:String):Void {
    this.offsetText = offsetText;
    this.keep = keep;
  }

  public function flipKeep():Void {
    keep = keep == "negative" ? "positive" : "negative";
  }

  public function offsetMm(unit:String = "mm"):Float {
    final parsed = DimensionInput.parse(offsetText, ParameterKind.Length, unit);
    return parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 0.0;
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (keep != "positive" && keep != "negative") return Err('Split keep side must be "positive" or "negative"');
    if (!keepEditable && keep != originalKeep) return Err("Edit the driving keep expression in HXON");
    if (!offsetEditable && offsetText != originalOffsetText) return Err("Edit the driving offset expression in HXON");
    final parsed = DimensionInput.parse(offsetText, ParameterKind.Length, doc.part.length_unit);
    if (!parsed.ok || parsed.name != null || !Math.isFinite(parsed.canonical)) {
      return Err("Enter a valid split offset");
    }
    final insert = create;
    if (insert != null) return insert(parsed.canonical, keep);
    var next = doc.hxon;
    if (offsetText != originalOffsetText) next = try next.setField(id, "offset", parsed.canonical + "mm");
    if (keep != originalKeep) next = try next.setField(id, "keep", Json.print(Text(keep)));
    return Ok(next.source);
  }

  static function findHxonSplit(doc:DocumentHxon, id:String):Null<HxonPartSplit> {
    for (s in doc.part.split) {
      if (s.header.id == id) return s;
    }
    for (body in doc.part.body) {
      for (s in body.split) {
        if (s.header.id == id) return s;
      }
    }
    return null;
  }
}

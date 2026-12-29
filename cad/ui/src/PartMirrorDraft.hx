package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartMirror;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import std.json.Json;

/** What one `block "mirror"` authors: exactly one of `datumId`, `plane` or `normal` places the plane. */
typedef PartMirrorSpec = {
  final datumId:Null<String>;
  final plane:Null<String>;
  final normal:Vector;
  final offsetMm:Float;
  final merge:Bool;
}

/** Creation callback and plane placement for a new `PartMirrorDraft`. */
typedef PartMirrorDraftOptions = {
  ?create:(PartMirrorSpec) -> Result<String, String>,
  ?sourceId:String,
  ?datumId:String,
  ?plane:String,
  ?normal:Vector,
  ?originMm:Vector,
  ?offsetMm:Float,
  ?merge:Bool
}

/**
 * Interactive live draft for a `.part.hxon` `block "mirror"` feature.
 * The plane is a datum plane, a canonical `XY` / `XZ` / `YZ` plane, or a free normal (a picked planar face), moved by
 * `offset` along its normal; `merge` keeps the original body. A datum plane places the mirror by itself: the kernel
 * reads no offset beside one.
 */
class PartMirrorDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final kind:String = "mirror";
  public final sourceId:String;
  public final datumId:Null<String>;
  public private(set) var plane:Null<String>;
  public private(set) var normal:Vector;
  public var offsetText:String;
  public var merge:Bool;
  public final offsetEditable:Bool;
  public final mergeEditable:Bool;
  public final planeEditable:Bool;
  final datumOriginMm:Vector;
  final authorsNormal:Bool;
  final mergeField:String;
  final originalPlane:Null<String>;
  final originalOffsetText:String;
  final originalMerge:Bool;
  final create:Null<(PartMirrorSpec) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?options:PartMirrorDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    create = options?.create;
    var initialOffset = 0.0;
    var initialMerge = true;
    if (create != null) {
      sourceId = options?.sourceId ?? "";
      datumId = options?.datumId;
      datumOriginMm = options?.originMm ?? Vector();
      final canonical = options?.plane;
      plane = canonical;
      final along = options?.normal;
      normal = along != null ? along.normalized() : canonicalNormal(canonical ?? "YZ");
      authorsNormal = false;
      mergeField = "merge";
      initialOffset = options?.offsetMm ?? 0.0;
      initialMerge = options?.merge ?? true;
      offsetEditable = datumId == null;
      mergeEditable = true;
      planeEditable = datumId == null;
    } else {
      final block = doc.blockById(id);
      final data = findHxonMirror(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the mirror feature first");
      sourceId = data.source ?? data.body ?? "";
      final datumRef = data.datum_plane;
      datumId = datumRef;
      final hasNormal = block.field("normal") != null;
      authorsNormal = hasNormal;
      if (datumRef != null) {
        final datum = doc.datumPlane(datumRef) ?? throw Exception("The mirror's datum plane is missing");
        datumOriginMm = datum.origin.scale(doc.document.metresPerUnit * 1000.0);
        plane = null;
        normal = datum.normal.normalized();
      } else {
        datumOriginMm = Vector();
        plane = hasNormal ? null : data.plane;
        normal = hasNormal || data.plane == null
          ? Vector(data.normal[0], data.normal[1], data.normal[2]).normalized() : canonicalNormal(data.plane);
      }
      // `merge` overrides `mode` in the kernel, so it is the one to edit wherever it is authored.
      mergeField = block.field("merge") == null && block.field("mode") != null ? "mode" : "merge";
      initialMerge = data.merge ?? (data.mode != "copy");
      initialOffset = datumRef == null ? data.offset.value : 0.0;
      offsetEditable = datumRef == null && PartDraftFields.isLiteral(block, "offset");
      mergeEditable = PartDraftFields.isLiteral(block, mergeField);
      planeEditable = datumRef == null && (hasNormal || PartDraftFields.isLiteral(block, "plane"));
    }
    originalPlane = plane;
    originalOffsetText = PartDraftFields.lengthText(initialOffset);
    offsetText = originalOffsetText;
    originalMerge = initialMerge;
    merge = initialMerge;
  }

  /** The unit normal the kernel gives a canonical plane; `XZ` mirrors along +Y. */
  public static function canonicalNormal(plane:String):Vector return switch plane {
    case "XY": Vector.Z();
    case "XZ": Vector.Y();
    default: Vector.X();
  };

  /** The canonical plane perpendicular to `normal`, or null when `normal` follows no axis. */
  public static function canonicalPlane(normal:Vector):Null<String> {
    for (plane in ["XY", "XZ", "YZ"]) {
      if (Math.abs(normal.dot(canonicalNormal(plane))) > 1.0 - 1e-9) return plane;
    }
    return null;
  }

  public static function isCanonicalPlane(value:String):Bool return switch value {
    case "XY" | "XZ" | "YZ": true;
    default: false;
  };

  /** Choose a canonical `XY` / `XZ` / `YZ` plane. A datum-plane mirror keeps its datum. */
  public function setPlane(value:String):Bool {
    if (!planeEditable || !isCanonicalPlane(value)) return false;
    plane = value;
    normal = canonicalNormal(value);
    return true;
  }

  public function setInput(offsetText:String, merge:Bool):Void {
    this.offsetText = offsetText;
    this.merge = merge;
  }

  public function toggleMerge():Void merge = !merge;

  public function offsetMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(offsetText, unit) ?? 0.0;

  /** A point on the mirror plane, in mm. */
  public function planeOriginMm(unit:String = "mm"):Vector
    return datumId != null ? datumOriginMm : normal.scale(offsetMm(unit));

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final refused = PartDraftFields.refusal(offsetEditable, offsetText != originalOffsetText, "offset")
      ?? PartDraftFields.refusal(mergeEditable, merge != originalMerge, "merge");
    if (refused != null) {
      return Err(datumId != null && offsetText != originalOffsetText
        ? "Move the datum plane to move this mirror" : refused);
    }
    final offset = PartDraftFields.lengthMm(offsetText, doc.part.length_unit);
    if (offset == null) return Err("Enter a valid mirror plane offset");
    final insert = create;
    if (insert != null) {
      return insert({
        datumId: datumId,
        plane: plane,
        normal: normal,
        offsetMm: offset,
        merge: merge
      });
    }
    var next = doc.hxon;
    final chosen = plane;
    if (chosen != null && chosen != originalPlane) {
      // An authored normal wins over `plane` in the kernel, so it is the field that must change.
      next = if (authorsNormal) try next.setField(id, "normal", '[${normal.x}, ${normal.y}, ${normal.z}]')
        else try next.setField(id, "plane", Json.print(Text(chosen)));
    }
    if (offsetText != originalOffsetText) next = try next.setField(id, "offset", offset + "mm");
    if (merge != originalMerge) {
      next = try next.setField(id, mergeField,
        if (mergeField == "mode") Json.print(Text(merge ? "both" : "copy")) else '$merge');
    }
    return Ok(next.source);
  }

  static function findHxonMirror(doc:DocumentHxon, id:String):Null<HxonPartMirror> {
    for (item in doc.part.mirror) {
      if (item.header.id == id) return item;
    }
    for (body in doc.part.body) {
      for (item in body.mirror) {
        if (item.header.id == id) return item;
      }
    }
    return null;
  }
}

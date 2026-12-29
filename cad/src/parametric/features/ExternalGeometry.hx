package materia.cad.parametric.features;

import CadKit;
import materia.cad.parametric.Feature;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;

/** Optional axis index, saved topology fingerprint, and outline group for `ExternalGeometry`. */
typedef ExternalGeometryOptions = {
  ?axis:Int,
  ?fingerprint:TopologyFingerprint,
  ?group:String
}

/**
  Geometry in a sketch that comes from the model: a model edge or vertex projected onto the sketch
  plane, or the model's origin or an axis. It is made of ordinary sketch points and entities, held where they were projected by
  constraints that are never shown (`ext.` ids), so user constraints and dimensions can name them like anything else. A model
  edge is found again after every recompute by its topological name; when it cannot be, the geometry stays where it last was and
  the external is `dangling` until it is relinked or its link is broken.
 */
class ExternalGeometry {
  /** The sketch ids this external owns start with this id: `x0`, `x0.a`, `x0.b`, … */
  public final id:String;
  /** "edge", "vertex", "origin" or "axis". */
  public final kind:String;
  /** What it becomes in the sketch: "line", "circle", "arc", "point" or "axis" (fixed when it is made). */
  public final shape:String;
  /** For an axis: 0, 1 or 2 for the model's x, y or z. */
  public final axis:Int;
  /** The feature whose result the edge or vertex belongs to; null for the origin and axes. */
  public final source:Null<Feature>;
  /** "reference": construction geometry, not part of profiles. "defining": ordinary geometry, part of profiles. */
  public var mode:String;
  /** "linked", or "dangling" when the model element could not be found (see `message`). */
  public var state:String = "linked";
  public var message:String = "";
  /** The link to the model element (edges and vertices); null while detached (undone, or before the feature is attached). */
  public var reference:Null<TopologyReference> = null;
  /** What the reference was last, kept while detached so it can be made again. */
  public var fingerprint:Null<TopologyFingerprint>;
  /** The id of the outline this external is one edge of (`addExternalFaceOutline`), or "". Mode, link breaking and removal act on the whole group. */
  public final group:String;

  public function new(id:String, kind:String, shape:String, source:Null<Feature>, mode:String,
      ?options:ExternalGeometryOptions) {
    this.id = id;
    this.kind = kind;
    this.shape = shape;
    this.source = source;
    this.mode = mode;
    this.axis = options?.axis ?? 0;
    this.fingerprint = options?.fingerprint;
    this.group = options?.group ?? "";
  }

  /** Makes the link to the model (a no-op for the origin and axes, and when it exists). */
  public function attach(owner:Feature):Void {
    if (reference != null || source == null || fingerprint == null)
      return;
    reference = TopologyReference.fromFingerprint(owner,
      kind == "vertex" ? CadKit.ShapeKind.Vertex : CadKit.ShapeKind.Edge, fingerprint, source);
  }

  /** Drops the link, remembering what it was. */
  public function detach():Void {
    final ref = reference;
    if (ref == null)
      return;
    fingerprint = ref.fingerprintData();
    ref.close();
    reference = null;
  }

  public function copy():ExternalGeometry {
    final result = ExternalGeometry(id, kind, shape, source, mode, {
      axis: axis,
      fingerprint: fingerprint,
      group: group
    }) {
      state,
      message,
      reference
    };
    return result;
  }

  /** The points this external owns, in the order its constraints use them. */
  public function pointIds():Array<String>
    return switch shape {
      case "circle": [id + ".c", id + ".r"];
      case "arc": [id + ".c", id + ".a", id + ".b"];
      case "point": [id + ".p"];
      default: [id + ".a", id + ".b"];
    };

  /** The entity (line, circle or arc), or null for a bare point. */
  public function entityId():Null<String>
    return shape == "point" ? null : id;

  /** The hidden constraints that hold the geometry where it was projected. */
  public function constraintIds():Array<String> {
    final result = [for (point in pointIds()) "ext." + point + ".fixed"];
    if (shape == "circle")
      result.push("ext." + id + ".on");
    return result;
  }
}

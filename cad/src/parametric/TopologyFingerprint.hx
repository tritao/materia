package materia.cad.parametric;

import CadKit;
import materia.cad.Shape;

/** Pure-data fields used to construct a `TopologyFingerprint`. */
typedef TopologyFingerprintData = {
  kind:CadKit.ShapeKind,
  surfaceKind:CadKit.SurfaceKind,
  curveKind:CadKit.CurveKind,
  x:Float,
  y:Float,
  z:Float,
  dx:Float,
  dy:Float,
  dz:Float,
  measure:Float,
  ?midpoint:Bool,
  ?name:String
}

/** Small geometric fallback key used when an operation has no direct mapping. */
class TopologyFingerprint {
  private static inline final AbsolutePositionTolerance:Float = 0.000001;
  private static inline final RelativePositionTolerance:Float = 0.00000001;
  private static inline final RelativeSizeTolerance:Float = 0.000001;
  private static inline final MinimumDirectionAgreement:Float = 0.999999;

  public final kind:CadKit.ShapeKind;
  public final surfaceKind:CadKit.SurfaceKind;
  public final curveKind:CadKit.CurveKind;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final dx:Float;
  public final dy:Float;
  public final dz:Float;
  public final measure:Float;

  /**
    Edges only: (x, y, z) is the edge's midpoint. The midpoint does not depend on the edge's orientation or, for a
    closed edge, on where its seam vertex lies.
   */
  public final midpoint:Bool;
  /**
    The element's topological name (plans/TOPOLOGICAL_NAMING.md), null for unnamed shapes.
    Resolution tries it first (`TopologyResolver`); the geometry above is then
    the tie-breaker and the fallback.
   */
  public final name:Null<String>;

  private function new(data:TopologyFingerprintData) {
    this.kind = data.kind;
    this.surfaceKind = data.surfaceKind;
    this.curveKind = data.curveKind;
    this.x = data.x;
    this.y = data.y;
    this.z = data.z;
    this.dx = data.dx;
    this.dy = data.dy;
    this.dz = data.dz;
    this.measure = data.measure;
    this.midpoint = data.midpoint ?? true;
    this.name = data.name;
  }

  public static function fromData(data:TopologyFingerprintData):TopologyFingerprint {
    return TopologyFingerprint(data);
  }

  /**
    `shape`'s fingerprint and name; an edge's position is its midpoint, or its first vertex when `midpoint` is false
    (older documents). The name is the element's own: a face or edge taken from a named shape keeps its name.
   */
  public static function capture(shape:Shape, midpoint:Bool = true):TopologyFingerprint {
    final measured = geometryOf(shape, midpoint);
    final names = shape.elementNames(measured.kind);
    if (names.length != 1) return measured;
    return TopologyFingerprint({
      kind: measured.kind,
      surfaceKind: measured.surfaceKind,
      curveKind: measured.curveKind,
      x: measured.x,
      y: measured.y,
      z: measured.z,
      dx: measured.dx,
      dy: measured.dy,
      dz: measured.dz,
      measure: measured.measure,
      midpoint: measured.midpoint,
      name: names[0]
    });
  }

  /** A short description for people choosing between elements: "planar face at (30, 20, 10), 1100 mm²". */
  public function describe():String {
    final at = 'at (${round(x)}, ${round(y)}, ${round(z)})';
    if (kind == CadKit.ShapeKind.Face) return '${surfaceWord()} face $at, ${round(measure)} mm²';
    if (kind == CadKit.ShapeKind.Edge) return '${curveWord()} edge $at, ${round(measure)} mm long';
    return 'vertex $at';
  }

  function surfaceWord():String {
    if (surfaceKind == CadKit.SurfaceKind.Plane) return "planar";
    if (surfaceKind == CadKit.SurfaceKind.Cylinder) return "cylindrical";
    if (surfaceKind == CadKit.SurfaceKind.Cone) return "conical";
    if (surfaceKind == CadKit.SurfaceKind.Sphere) return "spherical";
    if (surfaceKind == CadKit.SurfaceKind.Torus) return "toroidal";
    return "curved";
  }

  function curveWord():String {
    if (curveKind == CadKit.CurveKind.Line) return "straight";
    if (curveKind == CadKit.CurveKind.Circle) return "circular";
    if (curveKind == CadKit.CurveKind.Ellipse) return "elliptical";
    return "curved";
  }

  static function round(value:Float):Float return value.roundTo(2);

  /** `fingerprint`'s geometry alone, for resolution that must not consult names. */
  public static function withoutName(fingerprint:TopologyFingerprint):TopologyFingerprint {
    return TopologyFingerprint({
      kind: fingerprint.kind,
      surfaceKind: fingerprint.surfaceKind,
      curveKind: fingerprint.curveKind,
      x: fingerprint.x,
      y: fingerprint.y,
      z: fingerprint.z,
      dx: fingerprint.dx,
      dy: fingerprint.dy,
      dz: fingerprint.dz,
      measure: fingerprint.measure,
      midpoint: fingerprint.midpoint
    });
  }

  /** `shape`'s geometry alone. */
  static function geometryOf(shape:Shape, midpoint:Bool):TopologyFingerprint {
    final kind = shape.kind();
    if (kind == CadKit.ShapeKind.Face) {
      final surface = shape.surfaceKind();
      final center = shape.center();
      final normal = shape.faceNormal();
      return TopologyFingerprint({
        kind: kind,
        surfaceKind: surface,
        curveKind: CadKit.CurveKind.Unknown,
        x: center.get_x(),
        y: center.get_y(),
        z: center.get_z(),
        dx: normal.get_x(),
        dy: normal.get_y(),
        dz: normal.get_z(),
        measure: shape.faceArea(),
        midpoint: false
      });
    }
    if (kind == CadKit.ShapeKind.Edge) {
      final tangent = shape.tangentAt();
      var edgeCenter:CadKit.Vec3;
      if (midpoint) {
        edgeCenter = shape.positionAt(0.5);
      } else {
        final endpoint = shape.subshape(CadKit.ShapeKind.Vertex, 0);
        defer endpoint.close();
        edgeCenter = endpoint.position();
      }
      return TopologyFingerprint({
        kind: kind,
        surfaceKind: CadKit.SurfaceKind.Unknown,
        curveKind: shape.curveKind(),
        x: edgeCenter.get_x(),
        y: edgeCenter.get_y(),
        z: edgeCenter.get_z(),
        dx: tangent.get_x(),
        dy: tangent.get_y(),
        dz: tangent.get_z(),
        measure: shape.edgeLength(),
        midpoint: midpoint
      });
    }
    if (kind == CadKit.ShapeKind.Vertex) {
      final position = shape.position();
      return TopologyFingerprint({
        kind: kind,
        surfaceKind: CadKit.SurfaceKind.Unknown,
        curveKind: CadKit.CurveKind.Unknown,
        x: position.get_x(),
        y: position.get_y(),
        z: position.get_z(),
        dx: 0.0,
        dy: 0.0,
        dz: 0.0,
        measure: 0.0,
        midpoint: false
      });
    }
    throw ParametricError("topology references require faces, edges, or vertices");
  }

  /** How well `candidate` matches (see `scoreAgainst`); its kind and surface or curve kind are checked before it is measured. */
  public function score(candidate:Shape):Float {
    if (candidate.kind() != kind) return -1.0e30;
    if (kind == CadKit.ShapeKind.Face && candidate.surfaceKind() != surfaceKind) return -1.0e30;
    if (kind == CadKit.ShapeKind.Edge && candidate.curveKind() != curveKind) return -1.0e30;
    return scoreAgainst(geometryOf(candidate, midpoint));
  }

  /**
    How well a candidate's fingerprint matches this one: about 1 for the same face, edge or vertex up to
    numerical noise, -1e30 for anything else (another kind, surface or curve, direction, size or place).
    Fingerprints alone suffice, so a matcher without the geometry (an editor holding descriptors) agrees
    with one that has it. Edge positions are compared only between fingerprints with the same anchor.
   */
  public function scoreAgainst(candidate:TopologyFingerprint):Float {
    if (candidate.kind != kind) return -1.0e30;
    final offsetX = candidate.x - x;
    final offsetY = candidate.y - y;
    final offsetZ = candidate.z - z;
    final distance = Math.sqrt(offsetX * offsetX + offsetY * offsetY + offsetZ * offsetZ);
    var positionScale:Float;
    var normalizedSizeChange = 0.0;
    var directionAgreement = 1.0;
    if (kind == CadKit.ShapeKind.Face) {
      if (candidate.surfaceKind != surfaceKind) return -1.0e30;
      final referenceSize = Math.sqrt(measure);
      final candidateSize = Math.sqrt(candidate.measure);
      positionScale = Math.max(referenceSize, candidateSize);
      normalizedSizeChange = relativeSizeChange(referenceSize, candidateSize);
      final dot = dx * candidate.dx + dy * candidate.dy + dz * candidate.dz;
      if (dot < MinimumDirectionAgreement) return -1.0e30;
      directionAgreement = dot;
    } else if (kind == CadKit.ShapeKind.Edge) {
      if (candidate.curveKind != curveKind || candidate.midpoint != midpoint) return -1.0e30;
      final referenceSize = measure;
      final candidateSize = candidate.measure;
      positionScale = Math.max(referenceSize, candidateSize);
      normalizedSizeChange = relativeSizeChange(referenceSize, candidateSize);
      final tangentDot = Math.abs(dx * candidate.dx + dy * candidate.dy + dz * candidate.dz);
      if (tangentDot < MinimumDirectionAgreement) return -1.0e30;
      directionAgreement = tangentDot;
    } else if (kind == CadKit.ShapeKind.Vertex) {
      positionScale = 1.0;
    } else {
      return -1.0e30;
    }

    if (positionScale <= 1.0e-12 || normalizedSizeChange > RelativeSizeTolerance) return -1.0e30;
    final normalizedDistance = distance / positionScale;
    // Coordinates and measurements use CadKit's canonical millimetre units. Keep
    // fingerprint matching close enough to absorb numerical noise, not nearby topology.
    final maximumDistance = Math.max(AbsolutePositionTolerance, positionScale * RelativePositionTolerance);
    if (distance > maximumDistance) return -1.0e30;
    return directionAgreement - normalizedDistance - normalizedSizeChange;
  }

  private function relativeSizeChange(oldValue:Float, newValue:Float):Float {
    final difference = Math.abs(oldValue - newValue);
    final magnitude = Math.max(Math.abs(oldValue), Math.abs(newValue));
    return magnitude <= 1.0e-12 ? 0.0 : difference / magnitude;
  }
}

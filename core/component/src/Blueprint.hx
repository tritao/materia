package materia.component;

import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Kernel-free 3D frame in millimetres (origin + orthonormal basis axes). */
struct BlueprintPose {
  public final ox:Float = 0.0;
  public final oy:Float = 0.0;
  public final oz:Float = 0.0;
  public final xx:Float = 1.0;
  public final xy:Float = 0.0;
  public final xz:Float = 0.0;
  public final yx:Float = 0.0;
  public final yy:Float = 1.0;
  public final yz:Float = 0.0;
  public final zx:Float = 0.0;
  public final zy:Float = 0.0;
  public final zz:Float = 1.0;

  public static function identity():BlueprintPose return BlueprintPose();

  public static function translate(x:Float, y:Float, z:Float):BlueprintPose
    return BlueprintPose(x, y, z);

  /** Convert this 12-float basis frame into a canonical `materia.spatial.Transform3` (optionally scaling translation). */
  public function toTransform3(scale:Float = 1.0):Transform3 {
    final t = Transform3.fromBasis(Vec3(ox * scale, oy * scale, oz * scale), Vec3(xx, xy, xz), Vec3(yx, yy, yz),
      Vec3(zx, zy, zz));
    final q = t.rotation().canonical();
    return Transform3(t.x, t.y, t.z, q.x, q.y, q.z, q.w);
  }

  /** Build a `BlueprintPose` from a canonical `materia.spatial.Transform3` (optionally scaling translation). */
  public static function fromTransform3(t:Transform3, scale:Float = 1.0):BlueprintPose {
    final q = t.rotation().norm() > 1e-12 ? t.rotation().normalized() : Quat.identity();
    final m = q.toColumnMajorMatrix();
    return BlueprintPose(t.x * scale, t.y * scale, t.z * scale, m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]);
  }

  /** Construct a pose from translation (mm) and intrinsic Z-Y-X Euler angles in degrees (yaw, pitch, roll). */
  public static function fromEulerDeg(x:Float, y:Float, z:Float, yawDeg:Float, pitchDeg:Float,
      rollDeg:Float):BlueprintPose {
    if (yawDeg == 0.0 && pitchDeg == 0.0 && rollDeg == 0.0) return translate(x, y, z);
    return fromTransform3(Transform3.fromEulerDeg(x, y, z, yawDeg, pitchDeg, rollDeg));
  }

  /** Extract intrinsic Z-Y-X Euler angles in degrees (`yaw`, `pitch`, `roll`) matching `fromEulerDeg`. */
  public function toEulerDeg():{yaw:Float, pitch:Float, roll:Float} return toTransform3().toEulerDeg();

  /** Construct a rigid rotation around axis `(ux, uy, uz)` passing through pivot `(px, py, pz)` by `angleDeg`. */
  public static function rotationAroundAxisDeg(px:Float, py:Float, pz:Float, ux:Float, uy:Float, uz:Float,
      angleDeg:Float):BlueprintPose
    return fromTransform3(Transform3.rotationAroundAxisDeg(Vec3(px, py, pz), Vec3(ux, uy, uz), angleDeg));

  /** Compose this frame with `child` (`this * child`). Preserves reflections (`det = -1`) for preview mirror ops. */
  public function compose(child:BlueprintPose):BlueprintPose {
    final nox = ox + xx * child.ox + yx * child.oy + zx * child.oz;
    final noy = oy + xy * child.ox + yy * child.oy + zy * child.oz;
    final noz = oz + xz * child.ox + yz * child.oy + zz * child.oz;
    final nxx = xx * child.xx + yx * child.xy + zx * child.xz;
    final nxy = xy * child.xx + yy * child.xy + zy * child.xz;
    final nxz = xz * child.xx + yz * child.xy + zz * child.xz;
    final nyx = xx * child.yx + yx * child.yy + zx * child.yz;
    final nyy = xy * child.yx + yy * child.yy + zy * child.yz;
    final nyz = xz * child.yx + yz * child.yy + zz * child.yz;
    final nzx = xx * child.zx + yx * child.zy + zx * child.zz;
    final nzy = xy * child.zx + yy * child.zy + zy * child.zz;
    final nzz = xz * child.zx + yz * child.zy + zz * child.zz;
    return BlueprintPose(nox, noy, noz, nxx, nxy, nxz, nyx, nyy, nyz, nzx, nzy, nzz);
  }

  /** Rigid SE(3) inverse (`R^T`, `-R^T * o`). */
  public function invert():BlueprintPose return fromTransform3(toTransform3().inverse());

  /** Transform a 3D point `(x, y, z)` from this frame into world coordinates (`o + R * p`). */
  public function transformPoint(x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    return {
      x: ox + xx * x + yx * y + zx * z,
      y: oy + xy * x + yy * y + zy * z,
      z: oz + xz * x + yz * y + zz * z
    };
  }

  /** Transform a 3D direction vector `(x, y, z)` by this frame's rotation (`R * v`). */
  public function transformVector(x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    return {
      x: xx * x + yx * y + zx * z,
      y: xy * x + yy * y + zy * z,
      z: xz * x + yz * y + zz * z
    };
  }

  /** Element-wise closeness check on translation (`posTol`) and basis axes (`rotTol`). */
  public function closeTo(other:BlueprintPose, posTol:Float = 1e-3, rotTol:Float = 1e-3):Bool {
    return Math.abs(ox - other.ox) <= posTol && Math.abs(oy - other.oy) <= posTol && Math.abs(oz - other.oz) <= posTol
      && Math.abs(xx - other.xx) <= rotTol && Math.abs(xy - other.xy) <= rotTol && Math.abs(xz - other.xz) <= rotTol
      && Math.abs(yx - other.yx) <= rotTol && Math.abs(yy - other.yy) <= rotTol && Math.abs(yz - other.yz) <= rotTol
      && Math.abs(zx - other.zx) <= rotTol && Math.abs(zy - other.zy) <= rotTol && Math.abs(zz - other.zz) <= rotTol;
  }

  /** Euclidean distance in millimetres between this pose's origin and `other`'s origin. */
  public function positionError(other:BlueprintPose):Float
    return Vec3(ox, oy, oz).distanceTo(Vec3(other.ox, other.oy, other.oz));

  /** Geodesic SO(3) rotation angle error in radians between this pose and `other`. */
  public function rotationErrorRad(other:BlueprintPose):Float return toTransform3()
    .rotationErrorRad(other.toTransform3());

  public function isValid():Bool {
    final values = [ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz];
    for (v in values) {
      if (!Math.isFinite(v)) return false;
    }
    final xLen = Math.sqrt(xx * xx + xy * xy + xz * xz);
    final yLen = Math.sqrt(yx * yx + yy * yy + yz * yz);
    final zLen = Math.sqrt(zx * zx + zy * zy + zz * zz);
    if (Math.abs(xLen - 1.0) > 1e-3 || Math.abs(yLen - 1.0) > 1e-3 || Math.abs(zLen - 1.0) > 1e-3) return false;
    final xyDot = xx * yx + xy * yy + xz * yz;
    final xzDot = xx * zx + xy * zy + xz * zz;
    final yzDot = yx * zx + yy * zy + yz * zz;
    return Math.abs(xyDot) <= 1e-3 && Math.abs(xzDot) <= 1e-3 && Math.abs(yzDot) <= 1e-3;
  }
}

enum TopologyKind {
  Face;
  Edge;
  Axis;
  Vertex;
  Point;
}

/** Symbolic reference resolved to a concrete 3D frame by CadKit when geometry evaluates. */
struct TopologySelector {
  public final feature:String;
  public final kind:TopologyKind;
  public final selector:String;
}

/** A port is either positioned by pure math (DatumFrame) or attached to evaluated CAD topology. */
enum PortAnchor {
  DatumFrame(pose:BlueprintPose);
  TopologyAnchor(target:TopologySelector);
}

/** Named, typed connection point declared by a component blueprint. */
struct BlueprintPort {
  public final name:String;
  public final kind:String;
  public final anchor:PortAnchor;
  public final metadata:Map<String, Value>;

  public static function datum(name:String, kind:String, pose:BlueprintPose,
      ?metadata:Map<String, Value>):BlueprintPort
    return BlueprintPort(name, kind, DatumFrame(pose), metadata ?? Map());

  public static function topology(name:String, kind:String, feature:String, topoKind:TopologyKind,
      selector:String, ?metadata:Map<String, Value>):BlueprintPort
    return BlueprintPort(name, kind, TopologyAnchor(TopologySelector(feature, topoKind, selector)),
      metadata ?? Map());
}

/** Typed domain data attached to a blueprint (e.g. motor rating, purchasing, schedule). */
struct BlueprintFacet {
  public final kind:String;
  public final fields:Map<String, Value>;
}

/** One declarative feature record inside a procedural FeatureGraph body. */
struct BlueprintFeature {
  public final id:String;
  public final kind:String;
  public final fields:Map<String, Value>;
}

/** Pattern kind for declarative component arrays and reflections (`block "pattern"`). */
enum BlueprintPatternKind {
  Linear;
  Circular;
  Mirror;
}

/** Pure-data declarative pattern specification expanded deterministically into concrete occurrences. */
struct BlueprintPattern {
  public final id:String;
  public final kind:BlueprintPatternKind;
  public final source:String;
  public final label:String = "";
  public final count:Int = 1;
  public final spacing:Float = 0.0;
  public final axisX:Float = 1.0;
  public final axisY:Float = 0.0;
  public final axisZ:Float = 0.0;
  public final count2:Int = 1;
  public final spacing2:Float = 0.0;
  public final axis2X:Float = 0.0;
  public final axis2Y:Float = 1.0;
  public final axis2Z:Float = 0.0;
  public final centerX:Float = 0.0;
  public final centerY:Float = 0.0;
  public final centerZ:Float = 0.0;
  public final angleStepDeg:Float = 0.0;
  public final totalAngleDeg:Float = 360.0;
  public final hasAngleStep:Bool = false;
  public final rotateInstances:Bool = true;
  public final planeOriginX:Float = 0.0;
  public final planeOriginY:Float = 0.0;
  public final planeOriginZ:Float = 0.0;
  public final planeNormalX:Float = 1.0;
  public final planeNormalY:Float = 0.0;
  public final planeNormalZ:Float = 0.0;
  public final skip:ReadonlyArray<Int> = [];
}

/** One placed child occurrence inside a SubAssembly blueprint body. */
struct BlueprintChild {
  public final id:String;
  public final componentId:String;
  public final version:String;
  public final inputs:Map<String, Value>;
  public final pose:BlueprintPose;
  public final flexible:Bool = false;
  public final jointOverrides:Null<Map<String, Float>> = null;
}

/** Content-addressed external geometry asset reference declared by a blueprint (`import` block). */
struct PinnedAssetRef {
  public final asset:String;
  public final sha256:String;
  public final format:String;
}

/**
 * Pure-data source describing a single solid part body. `bodyName` selects one named body of a
 * multi-body `.part.hxon` (`"enclosure.part.hxon#lid"`); null is the whole part.
 */
enum PartBodySource {
  Features(features:ReadonlyArray<BlueprintFeature>);
  HxonSource(documentId:String, source:String, params:Map<String, Value>, ?bodyName:String);
}

/** How the host materializes a blueprint into a single solid part or nested sub-assembly. */
enum BlueprintBody {
  Part(source:PartBodySource);
  SubAssembly(children:ReadonlyArray<BlueprintChild>);
}

/** Pure-data output of evaluating a component. Contains no callbacks, native handles or solids. */
struct Blueprint {
  public final componentId:String;
  public final version:String;
  public final body:BlueprintBody;
  public final ports:ReadonlyArray<BlueprintPort>;
  public final facets:ReadonlyArray<BlueprintFacet>;
  public final findings:ReadonlyArray<ComponentDiagnostic>;
  public final assets:ReadonlyArray<PinnedAssetRef> = [];
  public final patterns:ReadonlyArray<BlueprintPattern> = [];

  /** Construct a `BlueprintBody.Part` backed by a procedural `BlueprintFeature` graph. */
  public static function featuresBody(features:ReadonlyArray<BlueprintFeature>):BlueprintBody
    return Part(Features(features));

  /**
   * Construct a `BlueprintBody.Part` backed by a `.part.hxon` document source and parameter map, or by
   * the one body `bodyName` of a multi-body document.
   */
  public static function hxonBody(documentId:String, source:String, params:Map<String, Value>,
      ?bodyName:String):BlueprintBody
    return Part(HxonSource(documentId, source, params, bodyName));

  /** A trimmed body name of a multi-body part, or why it cannot be one. */
  public static function parseBodyName(raw:String):Result<String, String> {
    final name = raw.trim();
    if (name == "") return Err("A body name must not be empty");
    if (name.contains("#")) return Err('A body name must not contain "#": "$name"');
    return Ok(name);
  }

  /** True when this blueprint represents a single solid part (rather than a `SubAssembly`). */
  public function isPart():Bool return body.match(Part(_));

  /** Extract the `PartBodySource` when this blueprint is a single solid part, or `null` for `SubAssembly`. */
  public function partSource():Null<PartBodySource> {
    return switch body {
      case Part(source): source;
      case SubAssembly(_): null;
    };
  }

  /** Extract the procedural `BlueprintFeature` list when backed by `Features`, or `null`. */
  public function partFeatures():Null<ReadonlyArray<BlueprintFeature>> {
    return switch body {
      case Part(Features(features)): features;
      case Part(HxonSource(_, _, _)), SubAssembly(_): null;
    };
  }

  /** Extract the `.part.hxon` source record when backed by `HxonSource`, or `null`. */
  public function hxonSource():Null<{
    documentId:String,
    source:String,
    params:Map<String, Value>,
    bodyName:Null<String>
  }> {
    return switch body {
      case Part(HxonSource(documentId, source, params, bodyName)):
        {documentId: documentId, source: source, params: params, bodyName: bodyName};
      case Part(Features(_)), SubAssembly(_):
        null;
    };
  }

  public function port(name:String):Null<BlueprintPort> {
    for (item in ports) {
      if (item.name == name) return item;
    }
    return null;
  }

  public function facet(kind:String):Null<BlueprintFacet> {
    for (item in facets) {
      if (item.kind == kind) return item;
    }
    return null;
  }

  public function facetsOf(kind:String):Array<BlueprintFacet>
    return [for (item in facets) if (item.kind == kind) item];

  public function hasErrors():Bool {
    for (finding in findings) {
      if (finding.severity == Error) return true;
    }
    return false;
  }

  public function hash():String return BlueprintHash.digest(this);
}

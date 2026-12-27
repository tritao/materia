package componentkit;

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

  /** Construct a pose from translation (mm) and intrinsic Z-Y-X Euler angles in degrees (yaw, pitch, roll). */
  public static function fromEulerDeg(x:Float, y:Float, z:Float, yawDeg:Float, pitchDeg:Float,
      rollDeg:Float):BlueprintPose {
    if (yawDeg == 0.0 && pitchDeg == 0.0 && rollDeg == 0.0) return translate(x, y, z);
    final degToRad = Math.PI / 180.0;
    final cy = Math.cos(yawDeg * degToRad);
    final sy = Math.sin(yawDeg * degToRad);
    final cp = Math.cos(pitchDeg * degToRad);
    final sp = Math.sin(pitchDeg * degToRad);
    final cr = Math.cos(rollDeg * degToRad);
    final sr = Math.sin(rollDeg * degToRad);
    return BlueprintPose(x, y, z, cy * cp, sy * cp, -sp, cy * sp * sr - sy * cr, sy * sp * sr + cy * cr, cp * sr,
      cy * sp * cr + sy * sr, sy * sp * cr - cy * sr, cp * cr);
  }

  /** Extract intrinsic Z-Y-X Euler angles in degrees (`yaw`, `pitch`, `roll`) matching `fromEulerDeg`. */
  public function toEulerDeg():{yaw:Float, pitch:Float, roll:Float} {
    final radToDeg = 180.0 / Math.PI;
    final rawSp = -xz;
    final sp = if (rawSp < -1.0) -1.0 else if (rawSp > 1.0) 1.0 else rawSp;
    final pitchRad = Math.asin(sp);
    final cp = Math.cos(pitchRad);
    var yawDeg = 0.0;
    var rollDeg = 0.0;
    if (Math.abs(cp) > 1e-6) {
      yawDeg = Math.atan2(xy, xx) * radToDeg;
      rollDeg = Math.atan2(yz, zz) * radToDeg;
    } else {
      yawDeg = Math.atan2(-yx, yy) * radToDeg;
    }
    final pitchDeg = pitchRad * radToDeg;
    return {
      yaw: Math.abs(yawDeg) < 1e-9 ? 0.0 : yawDeg,
      pitch: Math.abs(pitchDeg) < 1e-9 ? 0.0 : pitchDeg,
      roll: Math.abs(rollDeg) < 1e-9 ? 0.0 : rollDeg
    };
  }

  /** Construct a rigid rotation around axis `(ux, uy, uz)` passing through pivot `(px, py, pz)` by `angleDeg`. */
  public static function rotationAroundAxisDeg(px:Float, py:Float, pz:Float, ux:Float, uy:Float, uz:Float,
      angleDeg:Float):BlueprintPose {
    final lenSq = ux * ux + uy * uy + uz * uz;
    if (lenSq <= 1e-18 || angleDeg == 0.0) return identity();
    final invLen = 1.0 / Math.sqrt(lenSq);
    final nx = ux * invLen;
    final ny = uy * invLen;
    final nz = uz * invLen;
    final rad = angleDeg * Math.PI / 180.0;
    final c = Math.cos(rad);
    final s = Math.sin(rad);
    final t = 1.0 - c;

    final rxx = t * nx * nx + c;
    final rxy = t * nx * ny + s * nz;
    final rxz = t * nx * nz - s * ny;

    final ryx = t * nx * ny - s * nz;
    final ryy = t * ny * ny + c;
    final ryz = t * ny * nz + s * nx;

    final rzx = t * nx * nz + s * ny;
    final rzy = t * ny * nz - s * nx;
    final rzz = t * nz * nz + c;

    final rpx = rxx * px + ryx * py + rzx * pz;
    final rpy = rxy * px + ryy * py + rzy * pz;
    final rpz = rxz * px + ryz * py + rzz * pz;
    return BlueprintPose(px - rpx, py - rpy, pz - rpz, rxx, rxy, rxz, ryx, ryy, ryz, rzx, rzy, rzz);
  }

  /** Compose this SE(3) frame with `child` (`this * child`). */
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
  public function invert():BlueprintPose {
    final iox = -(xx * ox + xy * oy + xz * oz);
    final ioy = -(yx * ox + yy * oy + yz * oz);
    final ioz = -(zx * ox + zy * oy + zz * oz);
    return BlueprintPose(iox, ioy, ioz, xx, yx, zx, xy, yy, zy, xz, yz, zz);
  }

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
  public function positionError(other:BlueprintPose):Float {
    final dx = ox - other.ox;
    final dy = oy - other.oy;
    final dz = oz - other.oz;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  /** Geodesic SO(3) rotation angle error in radians between this pose and `other`. */
  public function rotationErrorRad(other:BlueprintPose):Float {
    final traceVal = (xx * other.xx + xy * other.xy + xz * other.xz)
      + (yx * other.yx + yy * other.yy + yz * other.yz)
      + (zx * other.zx + zy * other.zy + zz * other.zz);
    final raw = (traceVal - 1.0) * 0.5;
    final clamped = if (raw < -1.0) -1.0 else if (raw > 1.0) 1.0 else raw;
    return Math.acos(clamped);
  }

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

/** One placed child occurrence inside a SubAssembly blueprint body. */
struct BlueprintChild {
  public final id:String;
  public final componentId:String;
  public final version:String;
  public final inputs:Map<String, Value>;
  public final pose:BlueprintPose;
}

/** Content-addressed external geometry asset reference declared by a blueprint (`import` block). */
struct PinnedAssetRef {
  public final asset:String;
  public final sha256:String;
  public final format:String;
}

/** Pure-data source describing a single solid part body. */
enum PartBodySource {
  Features(features:ReadonlyArray<BlueprintFeature>);
  HxonSource(documentId:String, source:String, params:Map<String, Value>);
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

  /** Construct a `BlueprintBody.Part` backed by a procedural `BlueprintFeature` graph. */
  public static function featuresBody(features:ReadonlyArray<BlueprintFeature>):BlueprintBody
    return Part(Features(features));

  /** Construct a `BlueprintBody.Part` backed by a `.part.hxon` document source and parameter map. */
  public static function hxonBody(documentId:String, source:String, params:Map<String, Value>):BlueprintBody
    return Part(HxonSource(documentId, source, params));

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
  public function hxonSource():Null<{documentId:String, source:String, params:Map<String, Value>}> {
    return switch body {
      case Part(HxonSource(documentId, source, params)):
        {documentId: documentId, source: source, params: params};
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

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

  public static function identity():BlueprintPose return new BlueprintPose();

  public static function translate(x:Float, y:Float, z:Float):BlueprintPose
    return new BlueprintPose(x, y, z);

  public function isValid():Bool {
    final values = [ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz];
    for (v in values) if (!Math.isFinite(v)) return false;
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
    return new BlueprintPort(name, kind, DatumFrame(pose), metadata ?? new Map());

  public static function topology(name:String, kind:String, feature:String, topoKind:TopologyKind,
      selector:String, ?metadata:Map<String, Value>):BlueprintPort
    return new BlueprintPort(name, kind, TopologyAnchor(new TopologySelector(feature, topoKind, selector)),
      metadata ?? new Map());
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

/** How the host materializes a blueprint into geometry or nested components. */
enum BlueprintBody {
  FeatureGraph(features:ReadonlyArray<BlueprintFeature>);
  HxonPart(documentId:String, source:String, params:Map<String, Value>);
  PinnedAsset(path:String, sha256:String, format:String);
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

  public function port(name:String):Null<BlueprintPort> {
    for (item in ports) if (item.name == name) return item;
    return null;
  }

  public function facet(kind:String):Null<BlueprintFacet> {
    for (item in facets) if (item.kind == kind) return item;
    return null;
  }

  public function facetsOf(kind:String):Array<BlueprintFacet>
    return [for (item in facets) if (item.kind == kind) item];

  public function hasErrors():Bool {
    for (finding in findings) if (finding.severity == Error) return true;
    return false;
  }

  public function hash():String return BlueprintHash.digest(this);
}

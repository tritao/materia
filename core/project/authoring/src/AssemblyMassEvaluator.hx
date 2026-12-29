package materia.project.authoring;

import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintChild;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget;
import materia.component.MassBudget.AssemblyMassSummary;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.component.MassBudget.PlacedBody;
import materia.material.MaterialLibrary;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.expression.Value;

/** Optional inputs of a mass evaluation. */
typedef MassEvaluationOptions = {
  /**
   * Exact solids by body path: the occurrence ID, then `/child` for each sub-assembly level. Only their volume, centre
   * of gravity and inertia are used; material and stated mass still come from the component.
   */
  ?exact:Map<String, BodyMassProps>,
  /** Density of parts whose material is missing or unknown. */
  ?defaultDensityKgM3:Float
}

private typedef EvaluatedBody = {
  final body:BodyMassProps;
  final pose:BlueprintPose;
  final partNumber:Null<String>;
}

/**
 * Mass, centre of gravity and inertia of an evaluated assembly, without a CAD kernel. Each part takes its stated mass
 * if it has one, or else its volume times its material's density. The volume is exact when `exact` supplies the solid,
 * and otherwise the part's bounding box. Pattern instances and sub-assembly children count as bodies of their own.
 */
class AssemblyMassEvaluator {
  /** Aluminium, the default CadKit and SimKit use for a part with no material. */
  public static inline final DEFAULT_DENSITY_KG_M3 = 2700.0;
  static inline final MAX_DEPTH = 16;
  static final massKeys:ReadonlyArray<String> = ["mass", "massKg", "mass_kg"];

  public static function evaluate(assembly:EvaluatedAssembly, registry:Null<ComponentRegistry>,
      ?options:MassEvaluationOptions):AssemblyMassSummary {
    final placed:Array<PlacedBody> = [];
    for (occ in assembly.resolved) {
      for (item in occurrenceBodies(occ, registry, options, occ.pose)) placed.push(place(item));
    }
    return MassBudget.aggregate(placed, materialName);
  }

  /** The mass of one occurrence, children included, in the occurrence's own frame. */
  public static function evaluateOccurrence(occ:ResolvedOccurrence, registry:Null<ComponentRegistry>,
      ?options:MassEvaluationOptions):AssemblyMassSummary
    return MassBudget.aggregate([
      for (item in occurrenceBodies(occ, registry, options, BlueprintPose.identity())) place(item)
    ], materialName);

  /**
   * Total mass in kg by purchasing part number. A sub-assembly's bodies go to their own part numbers, or to the
   * sub-assembly's when none of them has one.
   */
  public static function massByPartNumber(assembly:EvaluatedAssembly, registry:Null<ComponentRegistry>,
      ?options:MassEvaluationOptions):Map<String, Float> {
    final out = Map<String, Float>();
    for (occ in assembly.resolved) {
      final bodies = occurrenceBodies(occ, registry, options, occ.pose);
      final own = bodies.any(b -> b.partNumber != null) ? null : partNumber(occ.blueprint);
      for (item in bodies) {
        final key = item.partNumber ?? own;
        if (key != null && item.body.massKg > 0.0) out.set(key, (out.get(key) ?? 0.0) + item.body.massKg);
      }
    }
    return out;
  }

  /** Display name of a body's material ID. */
  public static function materialName(id:String):String
    return id == "" ? "Unspecified" : MaterialLibrary.resolve(id)?.name ?? id;

  /** Density in kg/m3 for a component: stated outright, or its material's, or `fallback`. */
  public static function densityKgM3(bp:Null<Blueprint>, inputs:Map<String, Value>, fallback:Float):Float
    return positive(bp?.facet("materialkit.material")?.fields?.get("density"))
      ?? MaterialLibrary.densityKgPerM3(authoredMaterial(bp, inputs), fallback);

  /** Mass in kg the component states for itself, in a facet or else an input. */
  public static function statedMassKg(bp:Null<Blueprint>, inputs:Map<String, Value>):Null<Float> {
    if (bp != null) {
      for (facet in bp.facets) {
        final mass = firstPositive(facet.fields, massKeys);
        if (mass != null) return mass;
      }
    }
    return firstPositive(inputs, massKeys);
  }

  /** Bounds of a single part in millimetres, from its features or else its dimension parameters. */
  public static function partBoundsMm(bp:Blueprint, inputs:Map<String, Value>):Null<FeatureGraphBounds> {
    final source = bp.partSource();
    if (source == null) return null;
    if (FeatureGraphLowerer.lowerPartProgram(source) is Ok(program)) {
      final bounds = program == null ? null : FeatureGraphProgram.estimateBounds(program);
      if (bounds != null && isFiniteBounds(bounds)) return bounds;
    }
    final params = bp.hxonSource()?.params;
    if (params == null) return null;
    final sx = firstPositive(params, widthKeys) ?? firstPositive(inputs, widthKeys);
    final sy = firstPositive(params, depthKeys) ?? firstPositive(inputs, depthKeys);
    final sz = firstPositive(params, heightKeys) ?? firstPositive(inputs, heightKeys);
    if (sx == null || sy == null || sz == null) return null;
    return FeatureGraphBounds(-sx * 0.5, -sy * 0.5, 0.0, sx * 0.5, sy * 0.5, sz);
  }

  static final widthKeys:ReadonlyArray<String> = [
    "width",
    "widthMm",
    "length",
    "plate_width",
    "panel_width",
    "tote_length",
    "tray_width",
    "bed_width",
    "base_size",
    "finger_width",
    "x"
  ];
  static final depthKeys:ReadonlyArray<String> = [
    "depth",
    "depthMm",
    "plate_depth",
    "panel_thickness",
    "tote_width",
    "tray_depth",
    "bed_depth",
    "base_size",
    "reach_length",
    "y"
  ];
  static final heightKeys:ReadonlyArray<String> = [
    "height",
    "heightMm",
    "plate_thickness",
    "panel_height",
    "tote_height",
    "tray_height",
    "bed_height",
    "pedestal_height",
    "bowl_height",
    "barrel_length",
    "thickness",
    "step_height",
    "z"
  ];

  static function occurrenceBodies(occ:ResolvedOccurrence, registry:Null<ComponentRegistry>,
      options:Null<MassEvaluationOptions>, pose:BlueprintPose):Array<EvaluatedBody>
    return collect({path: occ.id, name: occ.label, inputs: occ.resolvedInputs}, occ.blueprint, pose, registry,
      options, 0);

  static function collect(at:{path:String, name:String, inputs:Map<String, Value>}, bp:Null<Blueprint>,
      pose:BlueprintPose, registry:Null<ComponentRegistry>, options:Null<MassEvaluationOptions>,
      depth:Int):Array<EvaluatedBody> {
    final children = childrenOf(bp);
    if (children.length > 0 && depth < MAX_DEPTH) {
      final bodies:Array<EvaluatedBody> = [];
      for (child in children) {
        final next = {path: '${at.path}/${child.id}', name: child.id, inputs: child.inputs};
        final placed = pose.compose(child.pose);
        for (item in collect(next, buildChild(child, registry), placed, registry, options, depth + 1))
          bodies.push(item);
      }
      final stated = statedMassKg(bp, at.inputs);
      if (stated == null) return bodies;
      var total = 0.0;
      for (item in bodies) total += item.body.massKg;
      // A sub-assembly's own stated mass is the total: its children keep their shares of it.
      if (total > 0.0) {
        return [
          for (item in bodies) {
            body: weighed(item.body, item.body.massKg * stated / total),
            pose: item.pose,
            partNumber: item.partNumber
          }
        ];
      }
    }
    return [{body: partBody(at, bp, options), pose: pose, partNumber: partNumber(bp)}];
  }

  static function childrenOf(bp:Null<Blueprint>):ReadonlyArray<BlueprintChild> {
    if (bp == null) return [];
    return switch bp.body {
      case SubAssembly(children): children;
      case Part(_): [];
    };
  }

  static function buildChild(child:BlueprintChild, registry:Null<ComponentRegistry>):Null<Blueprint> {
    if (registry == null) return null;
    if (registry.resolve(child.componentId, child.version) is Ok(descriptor)) {
      if (descriptor.build(child.inputs) is Ok(bp)) return bp;
    }
    return null;
  }

  static function partBody(at:{path:String, name:String, inputs:Map<String, Value>}, bp:Null<Blueprint>,
      options:Null<MassEvaluationOptions>):BodyMassProps {
    final authored = authoredMaterial(bp, at.inputs);
    final materialId = authored == null ? "" : MaterialLibrary.resolve(authored)?.id ?? authored;
    final density = densityKgM3(bp, at.inputs, options?.defaultDensityKgM3 ?? DEFAULT_DENSITY_KG_M3);
    final solid = options?.exact?.get(at.path);
    final shape = solid ?? boxOf(bp == null ? null : partBoundsMm(bp, at.inputs));
    final body = BodyMassProps(at.path, at.name, materialId, density, shape.volumeMm3,
      shape.volumeMm3 * MassBudget.M3_PER_MM3 * density, shape.localCogMm,
      shape.localInertiaKgM2.scaled(shape.densityKgM3 > 0.0 ? density / shape.densityKgM3 : 0.0), shape.source);
    final stated = statedMassKg(bp, at.inputs);
    return stated == null ? body : weighed(body, stated);
  }

  /** `body` with its mass set to `massKg`, keeping its geometry and material. */
  static function weighed(body:BodyMassProps, massKg:Float):BodyMassProps
    return BodyMassProps(body.occurrenceId, body.name, body.materialId, body.densityKgM3, body.volumeMm3, massKg,
      body.localCogMm, body.localInertiaKgM2.scaled(body.massKg > 0.0 ? massKg / body.massKg : 0.0), ExplicitFacet);

  /** A solid box filling `bounds`, at the density of water; a massless point without bounds. */
  static function boxOf(bounds:Null<FeatureGraphBounds>):BodyMassProps {
    final density = 1000.0;
    if (bounds == null)
      return BodyMassProps("", "", "", density, 0.0, 0.0, Vec3.zero(), InertiaTensor6(), AnalyticEstimate);
    final size = Vec3(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY, bounds.maxZ - bounds.minZ);
    final volume = size.x * size.y * size.z;
    final mass = volume * MassBudget.M3_PER_MM3 * density;
    final centre = Vec3((bounds.minX + bounds.maxX) * 0.5, (bounds.minY + bounds.maxY) * 0.5,
      (bounds.minZ + bounds.maxZ) * 0.5);
    return BodyMassProps("", "", "", density, volume, mass, centre, InertiaTensor6.solidBox(mass, size),
      AnalyticEstimate);
  }

  /** A mirrored instance has a left-handed pose, so the body takes the reflection and leaves a proper rotation. */
  static function place(item:EvaluatedBody):PlacedBody {
    final p = item.pose;
    final handedness = Vec3(p.xx, p.xy, p.xz).cross(Vec3(p.yx, p.yy, p.yz)).dot(Vec3(p.zx, p.zy, p.zz));
    if (handedness >= 0.0) return PlacedBody(item.body, p.toTransform3());
    final proper = BlueprintPose(p.ox, p.oy, p.oz, p.xx, p.xy, p.xz, p.yx, p.yy, p.yz, -p.zx, -p.zy, -p.zz);
    return PlacedBody(item.body.mirroredZ(), proper.toTransform3());
  }

  /** The material a component names: its material facet, a `material` input, or its part document's header. */
  public static function authoredMaterial(bp:Null<Blueprint>, inputs:Map<String, Value>):Null<String> {
    final fields = bp?.facet("materialkit.material")?.fields;
    if (fields != null) {
      final named = text(fields.get("id")) ?? text(fields.get("value"));
      if (named != null) return named;
    }
    final input = text(inputs.get("material"));
    if (input != null) return input;
    final hxon = bp?.hxonSource();
    if (hxon == null) return null;
    if (Document.parse(hxon.source) is Ok(doc)) {
      return if (doc.roots.length == 0) null else switch doc.roots[0].field("material")?.expression {
        case Text(name) if (name.trim() != ""): name.trim();
        default: null;
      };
    }
    return null;
  }

  /** The component's purchasing part number, or null when it has none or rolls up several. */
  static function partNumber(bp:Null<Blueprint>):Null<String> {
    if (bp == null) return null;
    var found:Null<String> = null;
    for (facet in bp.facets) {
      if (facet.kind != "machinekit.purchasing" && facet.kind != "supplykit.item") continue;
      final number = text(facet.fields.get("partNumber")) ?? text(facet.fields.get("sku"));
      if (number == null) continue;
      if (found != null && found != number) return null;
      found = number;
    }
    return found;
  }

  static function text(value:Null<Value>):Null<String> return switch value {
    case Text(s) if (s.trim() != ""): s.trim();
    default: null;
  };

  static function positive(value:Null<Value>):Null<Float> return switch value {
    case Number(n, _) if (Math.isFinite(n) && n > 0.0): n;
    default: null;
  };

  static function firstPositive(fields:Map<String, Value>, keys:ReadonlyArray<String>):Null<Float> {
    for (key in keys) {
      final value = positive(fields.get(key));
      if (value != null) return value;
    }
    return null;
  }

  static function isFiniteBounds(b:FeatureGraphBounds):Bool
    return Math.isFinite(b.minX) && Math.isFinite(b.minY) && Math.isFinite(b.minZ)
      && Math.isFinite(b.maxX) && Math.isFinite(b.maxY) && Math.isFinite(b.maxZ);
}

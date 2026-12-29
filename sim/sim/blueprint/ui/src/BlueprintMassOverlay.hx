package materia.sim.blueprint.ui;

import materia.cad.scene.CadSceneGeometry;
import materia.component.MassBudget.AssemblyMassSummary;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.MateHealthVisual;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/**
 * The centre-of-gravity reticle: a marker labelled with the total mass, crossed by three ticks along the principal
 * axes of inertia, smallest moment first. It is drawn with the overlay's labelled segments.
 */
class BlueprintMassOverlay {
  public static inline final ID_PREFIX = "mass:";
  public static final COG_RGB:ReadonlyArray<Float> = [0.96, 0.96, 0.96];
  public static final AXIS_RGB:ReadonlyArray<ReadonlyArray<Float>> = [
    [0.92, 0.26, 0.24],
    [0.30, 0.78, 0.33],
    [0.27, 0.52, 0.96]
  ];
  static inline final MIN_TICK_M = 0.02;

  /** Segments for `summary` in scene metres, or none when the assembly has no mass. */
  public static function visuals(summary:Null<AssemblyMassSummary>):Array<MateHealthVisual> {
    if (summary == null || summary.totalMassKg <= 0.0) return [];
    final cog = summary.worldCogMm.scale(CadSceneGeometry.METRES_PER_MILLIMETRE);
    final moments = summary.principalMomentsKgM2.toArray();
    // The largest radius of gyration is about a third of the assembly's length, so the ticks suit its size.
    final reach = Math.max(MIN_TICK_M, Math.sqrt(moments[2] / summary.totalMassKg));
    final out = [for (i in 0...3) {
      final half = summary.principalAxes[i].scale(reach);
      segment('axis-${i + 1}', cog.sub(half), cog.add(half), cog.add(half),
        'I${i + 1} ${formatInertia(moments[i])}', AXIS_RGB[i]);
    }];
    out.push(segment("cog", cog, cog, cog, 'CoG ${formatMass(summary.totalMassKg)}', COG_RGB));
    return out;
  }

  /** `kg` from one kilogram up, `g` below. */
  public static function formatMass(massKg:Float):String return massKg >= 1.0
    ? '${BlueprintQuantityInput.formatNumber(massKg)} kg'
    : '${BlueprintQuantityInput.formatNumber(massKg * 1000.0, 2)} g';

  /** `kg·m²`, or `kg·mm²` for parts too small to read in it. */
  public static function formatInertia(kgM2:Float):String return kgM2 >= 0.01
    ? '${BlueprintQuantityInput.formatNumber(kgM2)} kg·m²'
    : '${BlueprintQuantityInput.formatNumber(kgM2 * 1e6, 2)} kg·mm²';

  static function segment(name:String, from:Vec3, to:Vec3, labelAt:Vec3, label:String,
      rgb:ReadonlyArray<Float>):MateHealthVisual return {
        mateId: ID_PREFIX + name,
        health: Implied,
        fromOccurrence: "",
        toOccurrence: "",
        fromPointM: from.toArray(),
        toPointM: to.toArray(),
        midpointM: labelAt.toArray(),
        label: label,
        isPreCommitPreview: false,
        colorRgb: rgb.copy()
      };
}

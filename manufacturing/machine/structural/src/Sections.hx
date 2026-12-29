package materia.machine.structural;

import materia.machine.structural.FrameAssembly.StructuralProfile;

/** A profile's section as a beam sees it, millimetres: what `FrameAnalysis` stiffens and loads a member with. */
typedef SectionProperties = {
  /** Area, mm². */
  final area:Float;
  /** The centroid in the profile's local X and Y. */
  final centroidX:Float;
  final centroidY:Float;
  /** Second moments about centroidal axes parallel to local X (∫y² dA) and local Y (∫x² dA), and their product, mm⁴. */
  final ixx:Float;
  final iyy:Float;
  final ixy:Float;
  /** Saint-Venant torsion constant, mm⁴. */
  final torsion:Float;
}

/**
 * Section properties from a profile's own geometry: a slice of it is extruded and its centroidal inertia read back
 * (for a slice `L` long along Z, the solid's Ixx is `L ∫y² dA + A L³ / 12`), so every profile, slots and bores
 * included, is measured exactly as it is drawn. Only the torsion constant, which geometry does not give without
 * solving Saint-Venant's problem, comes from the profile (`torsionConstant`).
 */
class Sections {
  static inline final SLICE:Float = 1.0;

  public static function of(profile:StructuralProfile):SectionProperties {
    final slice = profile.geometry(SLICE);
    try {
      final properties = slice.massProperties();
      slice.close();
      final area = properties.volume / SLICE;
      final axial = area * SLICE * SLICE * SLICE / 12;
      return {
        area: area,
        centroidX: properties.centerOfMass.x,
        centroidY: properties.centerOfMass.y,
        ixx: (properties.inertia.xx - axial) / SLICE,
        iyy: (properties.inertia.yy - axial) / SLICE,
        ixy: -properties.inertia.xy / SLICE,
        torsion: profile.torsionConstant()
      };
    } catch (error:Exception) {
      slice.close();
      throw error;
    }
  }
}

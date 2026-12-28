package materia.casting;

import materia.casting.CastingFeature;
import materia.casting.CastingProfile.CastingSegment;

/** One finished wall contour for source CAD, former drawings and CAM. Positive
 * cornerRadius fillets a line polygon; an authored arc profile already carries
 * its exact radii and must not also request an implicit second fillet.
 */
class CastingFeatureContours {
  public static function contour(feature:CastingFeature):Array<CastingSegment> {
    try {
      final radius = feature.cornerRadius;
      final raw = switch feature.geometry.solid {
        case Cut(solid):
          switch solid {
            case Box(width, depth, _):
              CastingProfiles.rectangle(-width / 2, -depth / 2, width, depth);
            case Cylinder(diameter, _):
              if (radius != 0) throw "Circular profile has no sharp wall corners";
              CastingProfiles.circle(0, 0, diameter / 2);
          };
        case Prism(profile, _):
          CastingProfile.CastingProfileCodec.snapshot(materia.project.CanonicalJson.toJsonValue(profile));
        case Insert(_):
          throw "Insert recess must use its source exterior";
      };
      if (radius == 0) return raw;
      if (raw.any(segment -> segment.center
        != null)) {
        throw "Authored arc profile cannot also request implicit corner fillets";
      }
      return CastingProfiles.roundedPolygon([for (segment in raw) segment.start], radius);
    } catch (error:Exception) {
      throw "Casting feature " + feature.id + ": " + '$error';
    }
  }
}

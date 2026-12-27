package cadkit.threads;

import materia.project.ThreadSpecData;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;
import materia.project.ThreadSpecData.ThreadSpecDataValues;

/** Immutable nominal thread dimensions in millimetres; no helical B-rep is made. */
class ThreadSpec {
  /** ISO 724:2023 basic external minor-diameter reduction, in pitches. */
  public static inline final METRIC_EXTERNAL_MINOR_DIAMETER_RATIO:Float = 1.226869;
  public final toleranceClass:String;
  public var lead:Float {
    get return pitch * starts;
  }

  public function new(public final designation:String,
      public final majorDiameter:Float,
      public final pitch:Float,
      public final starts:Int = 1,
      public final hand:ThreadHand = RightHand,
      public final internal:Bool = false,
      toleranceClass:Null<String> = null,
      public final profile:ThreadProfile = Metric) {
    final tolerance = toleranceClass ?? (if (profile == Metric)(if (internal) "6H" else "6g") else "nominal");
    ThreadSpecDataValues.validate({
      designation: designation,
      majorDiameter: majorDiameter,
      pitch: pitch,
      starts: starts,
      hand: hand,
      internal: internal,
      toleranceClass: tolerance,
      profile: profile
    });
    this.toleranceClass = tolerance;
  }

  public function data():ThreadSpecData return {
    designation: designation,
    majorDiameter: majorDiameter,
    pitch: pitch,
    starts: starts,
    hand: hand,
    internal: internal,
    toleranceClass: toleranceClass,
    profile: profile
  };

  public static function fromData(data:ThreadSpecData):ThreadSpec return ThreadSpec(data.designation,
    data.majorDiameter,
    data.pitch,
    data.starts,
    data.hand,
    data.internal,
    data.toleranceClass,
    data.profile);

  /** Basic ISO metric external-thread minor diameter; tolerance allowances are not represented. */
  public function externalMinorDiameter():Float {
    if (internal
      || profile != Metric) {
      throw "External minor diameter is defined here only for ISO metric external threads";
    }
    return majorDiameter - METRIC_EXTERNAL_MINOR_DIAMETER_RATIO * pitch;
  }

  /** The same nominal thread on its mating face. */
  public function mating():ThreadSpec return ThreadSpec(designation,
    majorDiameter,
    pitch,
    starts,
    hand,
    !internal,
    if (profile == Metric)(if (internal) "6g" else "6H") else toleranceClass,
    profile);

  /** Matching dimensions do not imply that two faces are the same face. */
  public function matches(other:ThreadSpec):Bool return other != null
    && profile == other.profile && Math.abs(majorDiameter - other.majorDiameter) < 1e-6
    && Math.abs(pitch - other.pitch) < 1e-6 && starts == other.starts && hand == other.hand;
}

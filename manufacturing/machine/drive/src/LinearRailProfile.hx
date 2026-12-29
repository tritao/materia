package materia.machine.motion;

import std.collections.ReadonlyArray;

/**
 * One published load rating of a carriage, as its source states it: basic dynamic (C) and static (C0) load ratings
 * in N, and static rated moments in N·m where the source gives them. Sizing applies its own static safety factor
 * to `staticLoad`; no derating is folded in here.
 */
typedef LinearRailRating = {
  /** Who publishes it, e.g. "Vallder", "HIWIN G99TE24-2410". */
  final source:String;
  final reference:String;
  /** Basic dynamic load rating C, N, at `lifeBasisKm`. */
  final dynamicLoad:Float;
  /** Basic static load rating C0, N. */
  final staticLoad:Float;
  /** Rated travel life the dynamic rating refers to, km (50 for ball guides to HIWIN's convention). */
  final lifeBasisKm:Float;
  /** Static rated moments about the rail axis (roll), across it (pitch) and the mounting normal (yaw), N·m. */
  @:optional final rollMoment:Float;
  @:optional final pitchMoment:Float;
  @:optional final yawMoment:Float;
  /** False when the source only reproduces another's figures (resellers copying a manufacturer edition). */
  final original:Bool;
}

/** Counterbored rail mounting hole from the rail table: through bore d, counterbore D and depth h, in mm. */
typedef LinearRailBore = {
  final through:Float;
  final counterbore:Float;
  final depth:Float;
}

/** Catalogue mounting screw designation and nominal length in millimetres. */
typedef LinearRailMountScrew = {
  final size:String;
  final length:Float;
}

/**
 * A profile-rail carriage and the rail it runs on, in mm and kg. `designation` names the carriage (HGH15CA, MGN12C)
 * and `rail` the rail (HGR15R, MGNR12R); every carriage on one rail repeats that rail's fields.
 */
typedef LinearRailProfileSpec = {
  final designation:String;
  final rail:String;
  final family:String;
  final railWidth:Float;
  final railHeight:Float;
  final blockWidth:Float;
  final blockHeight:Float;
  final blockLength:Float;
  /** Spacing of the carriage's mounting holes along the rail (HIWIN's C). */
  final blockHoleSpacingAlong:Float;
  /** Spacing of the carriage's mounting holes across the rail (HIWIN's B). */
  final blockHoleSpacingAcross:Float;
  /** Thread of the carriage's tapped mounting holes, e.g. "M4". */
  final blockMountThread:String;
  /** Full thread depth of those holes, where the table gives it. */
  @:optional final blockMountThreadDepth:Float;
  final railHolePitch:Float;
  final railEndMargin:Float;
  /** Rail mounting screw from the rail table. */
  final railMountScrew:LinearRailMountScrew;
  final railBore:LinearRailBore;
  /** Datasheet masses: one carriage, and the rail per metre of length. */
  final blockMassKg:Float;
  final railMassKgPerMetre:Float;
  /** Published ratings; the first is the one sizing uses, that of the supplier the part is bought from. */
  final ratings:ReadonlyArray<LinearRailRating>;
  /** Assumed procurement target, not a measured or simulated preload. */
  @:optional final preloadTarget:String;
}

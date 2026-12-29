package materia.cam.additive;

import materia.spatial.Vec3;

typedef PrinterProfileOptions = {
  ?purgeHeight:Float,
  ?purgeWidth:Float,
  ?purgeSpeed:Float,
  ?home:Vec3,
  ?parkLift:Float,
  ?purgePrimeLength:Float
}

/**
 * The machine the slicer writes for: where the bed is and the start and end sequences. Positions are
 * machine metres. A model is centred on `bedCenterX/Y` and sits on the bed at z = 0.
 */
class PrinterProfile {
  /** The purge line along the front of the bed, printed before the first layer. */
  public final purgeStart:Vec3;
  /** Height and width of the purge bead. */
  public final purgeHeight:Float;
  public final purgeWidth:Float;
  public final purgeSpeed:Float;
  /** Stationary filament prime before the purge bead, metres; zero disables it. */
  public final purgePrimeLength:Float;
  /** Where homing leaves the nozzle, and where it goes when the print is done (after lifting `parkLift`). */
  public final home:Vec3;
  public final parkLift:Float;

  public function new(public final bedCenterX:Float,
      public final bedCenterY:Float,
      purgeStart:Vec3,
      public final purgeEnd:Vec3,
      ?options:PrinterProfileOptions) {
    final purgeHeight = options?.purgeHeight ?? 0.0003;
    final purgeWidth = options?.purgeWidth ?? 0.00045;
    final purgeSpeed = options?.purgeSpeed ?? 0.02;
    final parkLift = options?.parkLift ?? 0.02;
    final purgePrimeLength = options?.purgePrimeLength ?? 0.0015;
    if (!Math.isFinite(bedCenterX) || !Math.isFinite(bedCenterY)) throw "the bed centre must be finite";
    if (purgeStart == null
      || purgeEnd == null || purgeStart.distanceTo(purgeEnd) < 0.001) {
      throw "the purge line needs two distinct ends";
    }
    for (value in [purgeHeight, purgeWidth, purgeSpeed,
      parkLift]) {
      if (!Math.isFinite(value) || value <= 0.0) throw "profile heights, widths and speeds must be positive";
    }
    if (!Math.isFinite(purgePrimeLength)
      || purgePrimeLength < 0.0) {
      throw "purge prime must be a non-negative finite filament length";
    }
    this.purgePrimeLength = purgePrimeLength;
    this.purgeStart = purgeStart;
    this.purgeHeight = purgeHeight;
    this.purgeWidth = purgeWidth;
    this.purgeSpeed = purgeSpeed;
    this.parkLift = parkLift;
    this.home = options?.home ?? Vec3(0.0, 0.0, 0.01);
  }

  /** A 220 x 220 mm bed with the purge line 5 mm from its front edge. */
  public static function bed220():PrinterProfile return PrinterProfile(0.11,
    0.11,
    Vec3(0.03, 0.005, 0.0003),
    Vec3(0.11, 0.005, 0.0003));
}

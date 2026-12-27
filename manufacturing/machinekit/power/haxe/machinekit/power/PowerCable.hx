package machinekit.power;

import machinekit.component.BomItem;
import machinekit.component.BomRevision;
import machinekit.component.ComponentNumberKey;
import machinekit.component.Dimension;
import machinekit.component.Procurement.ProcurementCodec;

/**
 * A flexible copper power cable run: its conductors' cross-section, its cores and its length. It is not a member (it
 * has no place of its own until cable chains route it); it is the BOM line of the service connection it wires, and its
 * rating is what that connection may carry.
 */
class PowerCable {
  /**
   * Current a flexible PVC cord's conductor carries in free air, by cross-section (mm², A): the usual appliance-cord
   * ratings (EN 60335-1 table 11 class), taken as assumed rather than a derating for a particular installation.
   */
  static final RATINGS:Array<{area:Float, amps:Float}> = [
    {area: 0.75, amps: 6},
    {area: 1.0, amps: 10},
    {area: 1.5, amps: 16},
    {area: 2.5, amps: 25},
    {area: 4.0, amps: 32},
    {area: 6.0, amps: 40}
  ];
  /** Copper's resistivity at 20 °C, ohm mm² / m. */
  public static inline final COPPER_RESISTIVITY:Float = 0.0172;

  public final crossSection:Float;
  public final cores:Int;
  public final length:Float;

  public function new(crossSection:Float, cores:Int, length:Float) {
    if ([for (rating in RATINGS) if (rating.area == crossSection) rating].length != 1)
      throw 'A power cable is made in ${[for (rating in RATINGS) rating.area]} mm², not $crossSection';
    if (cores < 1 || !(length > 0) || !Math.isFinite(length))
      throw "A power cable needs a core and a positive length";
    this.crossSection = crossSection;
    this.cores = cores;
    this.length = length;
  }

  /** The current each conductor may carry, A. */
  public function ratedCurrent():Float {
    for (rating in RATINGS) {
      if (rating.area == crossSection) return rating.amps;
    }
    throw "unreachable";
  }

  /** Resistance of the run there and back (two conductors), ohms. */
  public function loopResistance():Float return 2 * COPPER_RESISTIVITY * length / 1000 / crossSection;

  public function bomItem():BomItem {
    var size = '${cores}x${Dimension.format(crossSection)}';
    return {
      partNumber: 'CABLE-FLEX-$size-L${Dimension.format(length)}',
      description: 'Flexible power cable $size mm², ${Dimension.format(length / 1000)} m',
      quantity: 1,
      material: "copper",
      fingerprint: BomRevision.fingerprint([
        '$cores',
        ComponentNumberKey.encode(crossSection),
        ComponentNumberKey.encode(length)
      ].join("|"), 1),
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [
        ProcurementCodec.requirement("crossSection", "mm2", null, null, crossSection),
        ProcurementCodec.requirement("cores", "count", null, null, cores),
        ProcurementCodec.requirement("length", "mm", null, null, length)
      ]
    };
  }
}

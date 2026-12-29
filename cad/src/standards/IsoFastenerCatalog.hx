package materia.cad.standards;

import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/**
 * The one table of metric ISO fasteners, by thread size (`cad/fasteners.hxon`). Lengths are stored as HXON reads them,
 * in metres; `mm` converts them.
 */
@:Block("fasteners")
@:Labels(0)
struct IsoFastenerCatalog {
  public final header:BlockHeader;
  public final socketHeadCapScrew:Array<SocketHeadCapScrewRow>;
  public final hexBolt:Array<HexBoltRow>;
  public final hexFlangeBolt:Array<HexFlangeBoltRow>;
  public final hexNut:Array<HexNutRow>;
  public final flatWasher:Array<FlatWasherRow>;
  public final countersunkScrew:Array<CountersunkScrewRow>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():IsoFastenerCatalog return Embed.hxon<IsoFastenerCatalog>("../../fasteners.hxon");

  /**
   * A length in mm. HXON keeps lengths in metres, where `3.4mm` is not exactly 3.4 / 1000; rounding to a whole nanometre
   * gives back the very number the catalog states.
   */
  public static function mm(metres:Float):Float return Math.fround(metres * 1e9) / 1e6;
}

/** ISO 4762. */
@:Block("socketHeadCapScrew")
@:Labels(1)
struct SocketHeadCapScrewRow {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final pitch:Float;
  @:Quantity("length") public final headDiameter:Float;
  @:Quantity("length") public final headHeight:Float;
  @:Quantity("length") public final socketSize:Float;
  @:Quantity("length") public final socketDepth:Float;
  @:Quantity("length") public final threadLength:Float;
  @:Quantity("length") public final tapDrill:Float;
  @:Quantity("length") public final clearanceFine:Float;
  @:Quantity("length") public final clearanceMedium:Float;
  @:Quantity("length") public final clearanceCoarse:Float;
  @:Quantity("length") public final counterboreDiameter:Float;
  @:Quantity("length") public final counterboreDepth:Float;
}

/** ISO 4017. */
@:Block("hexBolt")
@:Labels(1)
struct HexBoltRow {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final pitch:Float;
  @:Quantity("length") public final acrossFlats:Float;
  @:Quantity("length") public final headHeight:Float;
  @:Quantity("length") public final tapDrill:Float;
  @:Quantity("length") public final clearanceFine:Float;
  @:Quantity("length") public final clearanceMedium:Float;
  @:Quantity("length") public final clearanceCoarse:Float;
}

/** ISO 4162. */
@:Block("hexFlangeBolt")
@:Labels(1)
struct HexFlangeBoltRow {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final pitch:Float;
  @:Quantity("length") public final acrossFlats:Float;
  @:Quantity("length") public final headHeight:Float;
  @:Quantity("length") public final flangeDiameter:Float;
  @:Quantity("length") public final flangeThickness:Float;
  @:Quantity("length") public final bearingInnerDiameter:Float;
  @:Quantity("length") public final bearingOuterDiameter:Float;
  @:Quantity("length") public final threadLength:Float;
}

/** ISO 4032. */
@:Block("hexNut")
@:Labels(1)
struct HexNutRow {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final acrossFlats:Float;
  @:Quantity("length") public final height:Float;
}

/** ISO 7089. */
@:Block("flatWasher")
@:Labels(1)
struct FlatWasherRow {
  public final header:BlockHeader;
  @:Quantity("length") public final innerDiameter:Float;
  @:Quantity("length") public final outerDiameter:Float;
  @:Quantity("length") public final thickness:Float;
}

/** ISO 10642. */
@:Block("countersunkScrew")
@:Labels(1)
struct CountersunkScrewRow {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final headDiameter:Float;
  @:Quantity("length") public final headHeight:Float;
  @:Quantity("length") public final socketSize:Float;
  @:Quantity("length") public final socketDepth:Float;
}

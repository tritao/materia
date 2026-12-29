package materia.machine.standard;

import materia.machine.catalog.CatalogUnits.mm;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** Metric fasteners by thread size (`fasteners.hxon`). */
@:Block("fasteners")
@:Labels(0)
struct FastenerCatalog {
  public final header:BlockHeader;
  public final socketHeadCapScrew:Array<SocketHeadCapScrewBlock>;
  public final hexBolt:Array<HexBoltBlock>;
  public final hexFlangeBolt:Array<HexFlangeBoltBlock>;
  public final hexNut:Array<HexNutBlock>;
  public final flatWasher:Array<FlatWasherBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():FastenerCatalog return Embed.hxon<FastenerCatalog>("../fasteners.hxon");
}

/** ISO 4762; see `MetricScrewSpec`. */
@:Block("socketHeadCapScrew")
@:Labels(1)
struct SocketHeadCapScrewBlock {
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

  public function definition():MetricScrewSpec return {
    size: header.labels[0], diameter: mm(diameter), pitch: mm(pitch), headDiameter: mm(headDiameter),
    headHeight: mm(headHeight), socketSize: mm(socketSize), socketDepth: mm(socketDepth),
    threadLength: mm(threadLength), tapDrill: mm(tapDrill), clearanceFine: mm(clearanceFine),
    clearanceMedium: mm(clearanceMedium), clearanceCoarse: mm(clearanceCoarse),
    counterboreDiameter: mm(counterboreDiameter), counterboreDepth: mm(counterboreDepth)
  };
}

/** ISO 4017; see `HexBoltSpec`. */
@:Block("hexBolt")
@:Labels(1)
struct HexBoltBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final pitch:Float;
  @:Quantity("length") public final acrossFlats:Float;
  @:Quantity("length") public final headHeight:Float;
  @:Quantity("length") public final tapDrill:Float;
  @:Quantity("length") public final clearanceFine:Float;
  @:Quantity("length") public final clearanceMedium:Float;
  @:Quantity("length") public final clearanceCoarse:Float;

  public function definition():HexBoltSpec return {
    size: header.labels[0], diameter: mm(diameter), pitch: mm(pitch), acrossFlats: mm(acrossFlats),
    headHeight: mm(headHeight), tapDrill: mm(tapDrill), clearanceFine: mm(clearanceFine),
    clearanceMedium: mm(clearanceMedium), clearanceCoarse: mm(clearanceCoarse)
  };
}

/** ISO 4162; see `HexFlangeBoltSpec`. */
@:Block("hexFlangeBolt")
@:Labels(1)
struct HexFlangeBoltBlock {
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

  public function definition():HexFlangeBoltSpec return {
    size: header.labels[0], diameter: mm(diameter), pitch: mm(pitch), acrossFlats: mm(acrossFlats),
    headHeight: mm(headHeight), flangeDiameter: mm(flangeDiameter), flangeThickness: mm(flangeThickness),
    bearingInnerDiameter: mm(bearingInnerDiameter), bearingOuterDiameter: mm(bearingOuterDiameter),
    threadLength: mm(threadLength)
  };
}

/** ISO 4032; see `HexNutSpec`. */
@:Block("hexNut")
@:Labels(1)
struct HexNutBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final acrossFlats:Float;
  @:Quantity("length") public final height:Float;

  public function definition():HexNutSpec return {
    size: header.labels[0], diameter: mm(diameter), acrossFlats: mm(acrossFlats), height: mm(height)
  };
}

/** ISO 7089; see `FlatWasherSpec`. */
@:Block("flatWasher")
@:Labels(1)
struct FlatWasherBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final innerDiameter:Float;
  @:Quantity("length") public final outerDiameter:Float;
  @:Quantity("length") public final thickness:Float;

  public function definition():FlatWasherSpec return {
    size: header.labels[0], innerDiameter: mm(innerDiameter), outerDiameter: mm(outerDiameter),
    thickness: mm(thickness)
  };
}

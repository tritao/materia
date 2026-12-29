package materia.machine.standard;

import materia.machine.catalog.CatalogUnits.mm;
import materia.machine.standard.DeepGrooveBearing.DeepGrooveBearingSpec;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** Rolling bearings by basic designation (`bearings.hxon`). */
@:Block("bearings")
@:Labels(0)
struct BearingCatalog {
  public final header:BlockHeader;
  public final deepGroove:Array<DeepGrooveBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():BearingCatalog return Embed.hxon<BearingCatalog>("../bearings.hxon");
}

/** ISO 15; see `DeepGrooveBearingSpec`. */
@:Block("deepGroove")
@:Labels(1)
struct DeepGrooveBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final bore:Float;
  @:Quantity("length") public final outside:Float;
  @:Quantity("length") public final width:Float;
  @:Quantity("length") public final chamfer:Float;

  public function definition():DeepGrooveBearingSpec return {
    designation: header.labels[0], bore: mm(bore), outside: mm(outside), width: mm(width), chamfer: mm(chamfer)
  };
}

package materia.machine.structural;

import materia.machine.catalog.CatalogUnits.mm;
import materia.machine.structural.TSlotExtrusion.TSlotProfileSpec;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** Vendor T-slot profiles by designation (`tslot-profiles.hxon`). */
@:Block("tslotProfiles")
@:Labels(0)
struct TSlotProfileCatalog {
  public final header:BlockHeader;
  public final profile:Array<TSlotProfileBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():TSlotProfileCatalog return Embed.hxon<TSlotProfileCatalog>("../tslot-profiles.hxon");
}

/** See `TSlotProfileSpec`. */
@:Block("profile")
@:Labels(1)
struct TSlotProfileBlock {
  public final header:BlockHeader;
  public final family:String;
  @:Quantity("length") public final width:Float;
  @:Quantity("length") public final height:Float;
  @:Quantity("length") public final slotWidth:Float;
  @:Quantity("length") public final slotDepth:Float;
  @:Quantity("length") public final throatDepth:Float;
  @:Quantity("length") public final tWidth:Float;
  @:Quantity("length") public final headDepth:Float;
  @:Quantity("length") public final boreDiameter:Float;

  public function definition():TSlotProfileSpec return {
    designation: header.labels[0], family: family, width: mm(width), height: mm(height), slotWidth: mm(slotWidth),
    slotDepth: mm(slotDepth), throatDepth: mm(throatDepth), tWidth: mm(tWidth), headDepth: mm(headDepth),
    boreDiameter: mm(boreDiameter)
  };
}

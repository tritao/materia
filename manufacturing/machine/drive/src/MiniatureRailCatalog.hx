package materia.machine.motion;

import materia.machine.catalog.CatalogUnits.mm;
import materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
import materia.machine.motion.LinearRailProfile.LinearRailRating;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** HIWIN MGN rails and carriages (`miniature-rails.hxon`). */
@:Block("miniatureRails")
@:Labels(0)
struct MiniatureRailCatalog {
  public final header:BlockHeader;
  public final rail:Array<MiniatureRailBlock>;
  public final carriage:Array<MiniatureCarriageBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():MiniatureRailCatalog return Embed.hxon<MiniatureRailCatalog>("../miniature-rails.hxon");

  /** Every carriage with the fields of the rail it runs on; `rating` completes its load rating. */
  public function profiles(rating:(MiniatureCarriageBlock) -> LinearRailRating):Array<LinearRailProfileSpec> {
    final rails = [for (block in rail) block.header.labels[0] => block];
    return [for (block in carriage) {
      final on = rails.get(block.rail);
      if (on == null) throw 'Unknown miniature rail "${block.rail}"';
      block.definition(on, rating(block));
    }];
  }
}

/** A rail, which several carriages may run on. */
@:Block("rail")
@:Labels(1)
struct MiniatureRailBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final width:Float;
  @:Quantity("length") public final height:Float;
  @:Quantity("length") public final holePitch:Float;
  @:Quantity("length") public final endMargin:Float;
  public final mountScrew:RailScrewRecord;
  public final bore:RailBoreRecord;
  @:Quantity("mass/length") public final linearMass:Float;
}

/** See `LinearRailMountScrew`. */
struct RailScrewRecord {
  public final size:String;
  @:Quantity("length") public final length:Float;
}

/** See `LinearRailBore`. */
struct RailBoreRecord {
  @:Quantity("length") public final through:Float;
  @:Quantity("length") public final counterbore:Float;
  @:Quantity("length") public final depth:Float;
}

/** A carriage and the rail it runs on. */
@:Block("carriage")
@:Labels(1)
struct MiniatureCarriageBlock {
  public final header:BlockHeader;
  public final rail:String;
  @:Quantity("length") public final width:Float;
  @:Quantity("length") public final height:Float;
  @:Quantity("length") public final length:Float;
  @:Quantity("length") public final holeSpacingAlong:Float;
  @:Quantity("length") public final holeSpacingAcross:Float;
  public final mountThread:String;
  @:Quantity("length") public final mountThreadDepth:Float;
  @:Quantity("mass") public final mass:Float;
  @:Quantity("force") public final dynamicLoad:Float;
  @:Quantity("force") public final staticLoad:Float;
  @:Quantity("torque") public final rollMoment:Float;
  @:Quantity("torque") public final pitchMoment:Float;
  @:Quantity("torque") public final yawMoment:Float;

  public function definition(on:MiniatureRailBlock, rating:LinearRailRating):LinearRailProfileSpec return {
    designation: header.labels[0], rail: rail, family: "HIWIN", railWidth: mm(on.width), railHeight: mm(on.height),
    blockWidth: mm(width), blockHeight: mm(height), blockLength: mm(length),
    blockHoleSpacingAlong: mm(holeSpacingAlong), blockHoleSpacingAcross: mm(holeSpacingAcross),
    blockMountThread: mountThread, blockMountThreadDepth: mm(mountThreadDepth), railHolePitch: mm(on.holePitch),
    railEndMargin: mm(on.endMargin), railMountScrew: {size: on.mountScrew.size, length: mm(on.mountScrew.length)},
    railBore: {through: mm(on.bore.through), counterbore: mm(on.bore.counterbore), depth: mm(on.bore.depth)},
    blockMassKg: mass, railMassKgPerMetre: on.linearMass, ratings: [rating]
  };
}

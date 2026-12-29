package materia.machine.extrusion;

import materia.machine.catalog.CatalogUnits.mm;
import materia.machine.extrusion.ExtrusionCatalog.ExtrusionSeries;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** Generic slot systems by ID (`extrusion-series.hxon`). */
@:Block("extrusionSeries")
@:Labels(0)
struct ExtrusionSeriesCatalog {
  public final header:BlockHeader;
  public final series:Array<ExtrusionSeriesBlock>;

  /** The catalog compiled in, as new constants. */
  public static function builtIn():ExtrusionSeriesCatalog return Embed.hxon<ExtrusionSeriesCatalog>("../extrusion-series.hxon");
}

/** See `ExtrusionSeries`. */
@:Block("series")
@:Labels(1)
struct ExtrusionSeriesBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final grid:Float;
  @:Quantity("length") public final opening:Float;
  @:Quantity("length") public final undercut:Float;
  @:Quantity("length") public final depth:Float;
  @:Quantity("length") public final lip:Float;
  @:Quantity("length") public final bore:Float;
  public final threads:Array<String>;
  public final bracketThread:String;

  public function definition():ExtrusionSeries return {
    id: header.labels[0], grid: mm(grid), opening: mm(opening), undercut: mm(undercut), depth: mm(depth),
    lip: mm(lip), bore: mm(bore), threads: threads.copy(), bracketThread: bracketThread
  };
}

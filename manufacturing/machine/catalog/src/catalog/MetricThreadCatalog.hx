package materia.machine.catalog;

import materia.machine.catalog.CatalogUnits.mm;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.thread.Once;

/** Nominal ISO metric coarse thread geometry shared by fasteners and mounting hole helpers. */
typedef MetricThreadRow = {
  final size:String;
  final diameter:Float;
  final pitch:Float;
  final tapDrill:Float;
}

/** The root of `metric-threads.hxon`. */
@:Block("metricThreads")
@:Labels(0)
struct MetricThreadData {
  public final header:BlockHeader;
  public final thread:Array<MetricThreadBlock>;
}

/** One `thread "<size>"` block. */
@:Block("thread")
@:Labels(1)
struct MetricThreadBlock {
  public final header:BlockHeader;
  @:Quantity("length") public final diameter:Float;
  @:Quantity("length") public final pitch:Float;
  @:Quantity("length") public final tapDrill:Float;

  public function definition():MetricThreadRow
    return {size: header.labels[0], diameter: mm(diameter), pitch: mm(pitch), tapDrill: mm(tapDrill)};
}

/** ISO metric coarse thread lookup table (M3-M20), matching `SocketHeadCapScrew.catalog()`. */
class MetricThreadCatalog {
  static final table = Once<Catalog<MetricThreadRow>>();

  public static function catalog():Catalog<MetricThreadRow> {
    return table.get(() -> Catalog("metric thread",
      row -> row.size,
      [for (block in Embed.hxon<MetricThreadData>("../../metric-threads.hxon").thread) block.definition()],
      _ -> ({
        source: "ISO 261 / ISO 262 metric coarse thread table",
        standard: "ISO 261",
        standardEdition: null,
        dimensionKind: CatalogMetadata.DimensionKind.Nominal,
        conformance: CatalogMetadata.Conformance.NominalEnvelope
      })));
  }
}

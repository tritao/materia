package machinekit.catalog;

/** Nominal ISO metric coarse thread geometry shared by fasteners and mounting hole helpers. */
typedef MetricThreadRow = {
  var size:String;
  var diameter:Float;
  var pitch:Float;
  var tapDrill:Float;
}

/** ISO metric coarse thread lookup table (M3-M20), matching `SocketHeadCapScrew.catalog()`. */
class MetricThreadCatalog {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<MetricThreadRow>>();

  public static function catalog():Catalog<MetricThreadRow> {
    return table.get(() -> Catalog("metric thread", row -> row.size, [
      {size: "M3", diameter: 3.0, pitch: 0.5, tapDrill: 2.5},
      {size: "M4", diameter: 4.0, pitch: 0.7, tapDrill: 3.3},
      {size: "M5", diameter: 5.0, pitch: 0.8, tapDrill: 4.2},
      {size: "M6", diameter: 6.0, pitch: 1.0, tapDrill: 5.0},
      {size: "M8", diameter: 8.0, pitch: 1.25, tapDrill: 6.8},
      {size: "M10", diameter: 10.0, pitch: 1.5, tapDrill: 8.5},
      {size: "M12", diameter: 12.0, pitch: 1.75, tapDrill: 10.2},
      {size: "M14", diameter: 14.0, pitch: 2.0, tapDrill: 12.0},
      {size: "M16", diameter: 16.0, pitch: 2.0, tapDrill: 14.0},
      {size: "M20", diameter: 20.0, pitch: 2.5, tapDrill: 17.5},
    ], _ -> ({
      source: "ISO 261 / ISO 262 metric coarse thread table",
      standard: "ISO 261",
      standardEdition: null,
      dimensionKind: CatalogMetadata.DimensionKind.Nominal,
      conformance: CatalogMetadata.Conformance.NominalEnvelope
    })));
  }
}

import materia.machine.catalog.Catalog;
import materia.machine.extrusion.ExtrusionCatalog;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.LinearRailSystem;
import materia.machine.motion.NemaStepper;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexBolt;
import materia.machine.standard.HexFlangeBolt;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.TSlotExtrusion;
import std.wire.JsonWire;

/** The hardware catalogs embedded from HXON hold exactly the rows, in the order, that the hardcoded tables did. */
class HardwareCatalogTests {
  /** One line a row: its catalog, its key, and the record with every number in full. */
  static function snapshot():Array<String> {
    final lines:Array<String> = [];
    function add<T>(catalog:Catalog<T>, encode:(T) -> String):Void {
      for (key in catalog.designations()) lines.push('${catalog.kind}\t$key\t${encode(catalog.get(key))}');
    }
    add(SocketHeadCapScrew.catalog(), row -> JsonWire.encode(row));
    add(HexBolt.catalog(), row -> JsonWire.encode(row));
    add(HexFlangeBolt.catalog(), row -> JsonWire.encode(row));
    add(HexNut.catalog(), row -> JsonWire.encode(row));
    add(FlatWasher.catalog(), row -> JsonWire.encode(row));
    add(DeepGrooveBearing.catalog(), row -> JsonWire.encode(row));
    add(NemaStepper.catalog(), row -> JsonWire.encode(row));
    add(NemaStepper.variantCatalog(), row -> JsonWire.encode(row));
    add(NemaStepper.ratingCatalog(), row -> JsonWire.encode(row));
    add(LeadshineServo.catalog(), row -> JsonWire.encode(row));
    add(LinearRailSystem.catalog(), row -> JsonWire.encode(row));
    add(TSlotExtrusion.catalog(), row -> JsonWire.encode(row));
    for (id in ExtrusionCatalog.seriesIds())
      lines.push('extrusion series\t$id\t${JsonWire.encode(ExtrusionCatalog.series(id))}');
    return lines;
  }

  public static function run():Void {
    final golden = Embed.text("../golden/hardware-catalogs.tsv").trim().split("\n");
    final actual = snapshot();
    for (i in 0...golden.length) {
      if (i >= actual.length || actual[i] != golden[i])
        throw 'Hardware catalog row differs from the golden one\n  expected ${golden[i]}\n  actual   ${actual[i]}';
    }
    if (actual.length != golden.length) throw 'Expected ${golden.length} hardware catalog rows, found ${actual.length}';
    println('HardwareCatalogTests: ${actual.length} rows exact');
  }

  public static function main():Void run();
}

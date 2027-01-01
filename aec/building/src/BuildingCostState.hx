package materia.building;

import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.building.HousingCost.HousingPrices;
import std.Exception;
import std.Observable;
import std.fs.Files;

/** Per-document cost comparison state. Pure, headless, and WASM-safe. */
class BuildingCostState implements Observable {
  public var active = false;
  public var current:Null<HousingCost>;
  public var baseline:Null<HousingMeasures>;
  public var prices = standardPrices();
  public var priceName = "Pataias PT · indicative rates";
  public var baselineName = "Session baseline";
  public var message = "";

  /** The framing that the current design and a loaded baseline are measured with. */
  public var domains:BuildingDomains;

  public function new(?domains:BuildingDomains) {
    this.domains = domains ?? BuildingDomains();
  }

  function measure(plan:Plan):Result<HousingMeasures, String> {
    final steel = domains.steel;
    if (steel == null) return Err("Cost comparison needs structural framing");
    return Ok((try steel.takeoff(plan)).measures);
  }

  public function refresh(plan:Plan):Void {
    if (!active) return;
    current = null;
    message = "";
    try {
      switch measure(plan) {
        case Ok(m):
          current = HousingCost(m, prices);
          if (baseline == null) baseline = m;
        case Err(e): message = e;
      }
    } catch (e:Exception) message = "Cannot price this frame · " + '${e}';
  }

  /** Replace the comparison baseline with the current accepted measures. */
  public function pinCurrentAsBaseline():Void {
    final activeCost = current;
    if (activeCost == null) return;
    baseline = activeCost.measures;
    baselineName = "Session baseline";
    message = "Current design pinned for this session.";
  }

  /** Load a comparison baseline design from HXON text without changing the active design. */
  public function loadBaselineSource(source:String, name:String):Void {
    try {
      switch Plan.load(source, domains.framing, domains.extensions()) {
        case Err(e): message = e;
        case Ok(plan): switch measure(plan) {
            case Err(e): message = e;
            case Ok(m):
              baseline = m;
              baselineName = name;
              message = "Baseline loaded. The current design is unchanged.";
          }
      }
    } catch (e:Exception) message = "Cannot load file · " + '${e}';
  }

  /** Load a custom TSV rate table and reprice the current design against it. */
  public function loadPricesSource(source:String, name:String):Void {
    try {
      switch HousingPrices.parse(source) {
        case Err(e): message = e;
        case Ok(table):
          prices = table;
          priceName = name;
          final activeCost = current;
          if (activeCost != null) current = HousingCost(activeCost.measures, table);
          message = "Both designs use the imported prices.";
      }
    } catch (e:Exception) message = "Cannot load file · " + '${e}';
  }

  /** Parse the built-in indicative Pataias PT rate table. */
  public static function standardPrices():HousingPrices return switch HousingPrices.parse(HousingPrices.defaults()) {
    case Ok(table): table;
    case Err(reason): throw Exception('The standard price table is invalid: $reason');
  };

  /** Write the default rate table TSV template to `path`. */
  public static function saveTemplate(path:String):Result<String, String> {
    if (!path.toLowerCase().endsWith(".tsv")) return Err("Choose a TSV filename.");
    return switch Files.writeAtomicText(path, HousingPrices.defaults()) {
      case Ok(): Ok("Edit the TSV, then load rates to apply it.");
      case Err(e): Err("Cannot save prices · " + '${e}');
    };
  }

  /** Write either the cost comparison CSV or the roof panel cut list CSV to `path`. */
  public static function saveCsv(cost:HousingCost, base:HousingMeasures, panels:Bool,
      path:String):Result<Void, String> {
    if (!panels) return QuantityExport.save(path, cost.csv(base));
    final layout = cost.measures.panels;
    return layout == null ? Err("This roof has no panel layout") : QuantityExport.save(path, layout.csv());
  }
}

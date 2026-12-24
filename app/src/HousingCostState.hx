package app;

import archkit.HousingCost;
import archkit.HousingCost.HousingPrices;
import archkit.HousingMeasures;
import archkit.Plan;
import materia.project.FileAccess;
import std.Exception;

/** Per-document comparison. Only accepted plans replace the current measurement. */
class HousingCostState implements std.Observable {
  public var active = false;
  public var current:Null<HousingCost>;
  public var baseline:Null<HousingMeasures>;
  public var prices = standardPrices();
  public var priceName = "Pataias PT · indicative rates";
  public var baselineName = "Session baseline";
  public var message = "";

  public function new() {}

  public function refresh(plan:Plan):Void {
    if (!active) return;
    current = null;
    message = "";
    try {
      switch HousingMeasures.read(plan) {
        case Ok(m):
          current = new HousingCost(m, prices);
          if (baseline == null) baseline = m;
        case Err(e): message = e;
      }
    } catch (e:Exception) message = "Cannot price this frame · " + '${e}';
  }

  public function saveTemplate(files:Null<SceneFileDialogs>):Void {
    if (files == null) return;
    files.chooseExport("Save default prices", "pataias-pt.tsv", (path, error) -> {
      if (error != null) message = error;
      else if (path != null) {
        if (!path.toLowerCase().endsWith(".tsv")) {
          message = "Choose a TSV filename.";
          return;
        }
        message = switch std.fs.Files.writeAtomicText(path, HousingPrices.defaults()) {
          case Ok(): "Edit the TSV, then load rates to apply it.";
          case Err(e): "Cannot save prices · " + '${e}';
        }
      }
    });
  }

  static function standardPrices():HousingPrices return switch HousingPrices.parse(HousingPrices.defaults()) {
    case Ok(table): table;
    case Err(reason): throw new Exception('The standard price table is invalid: $reason');
  };

  public function load(editor:ArchitectureSession, files:Null<SceneFileDialogs>, design:Bool):Void {
    if (files == null) return;
    final snapshot = current;
    files.chooseImport(design ? "Comparison baseline · HXON" : "Pataias prices · TSV", (path, error) -> {
      if (error != null) {
        message = error;
        return;
      }
      if (path == null) return;
      if (!active || editor.tool != "Quantities" || current != snapshot || editor.draft != editor.accepted) {
        message = "Model changed. Choose the file again.";
        return;
      }
      try {
        final source = FileAccess.readText(path);
        if (design) {
          switch Plan.load(source) {
            case Err(e): message = e;
            case Ok(plan): switch HousingMeasures.read(plan) {
                case Err(e): message = e;
                case Ok(m):
                  baseline = m;
                  baselineName = std.fs.Path.of(path).name();
                  message = "Baseline loaded. The current design is unchanged.";
              }
          }
          return;
        }
        switch HousingPrices.parse(source) {
          case Err(e): message = e;
          case Ok(table):
            prices = table;
            priceName = std.fs.Path.of(path).name();
            final activeCost = current;
            if (activeCost != null) current = new HousingCost(activeCost.measures, table);
            message = "Both designs use the imported prices.";
        }
      } catch (e:Exception) message = "Cannot load file · " + '${e}';
    });
  }

  public function exportCosts(editor:ArchitectureSession, files:Null<SceneFileDialogs>, panels:Bool = false):Void {
    final snapshot = current, base = baseline;
    if (files == null || snapshot == null || base == null) return;
    final layout = snapshot.measures.panels;
    if (panels && layout == null) return;
    final csv = panels && layout != null ? layout.csv() : snapshot.csv(base);
    files.chooseExport(panels ? "Export roof panel cuts" : "Export cost comparison",
      panels ? "Roof-panels.csv" : "Costs.csv", (path, error) -> {
        if (error != null) message = error;
        else if (path != null) {
          if (!active || editor.tool != "Quantities" || current != snapshot || base != baseline
            || editor.draft != editor.accepted) {
            message = "Comparison changed. Export again.";
            return;
          }
          message = switch archkit.QuantityExport.save(path, csv) {
            case Ok(): "Saved " + path;
            case Err(e): e;
          }
        }
      });
  }
}

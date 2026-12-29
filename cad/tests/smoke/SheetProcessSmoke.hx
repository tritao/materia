import materia.cad.sheetmetal.BendDimensions;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.BendProcess;
import materia.cad.sheetmetal.process.CalibrationEntry;
import materia.cad.sheetmetal.process.CalibrationTable;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.material.sheetmetal.KFactorTable;
import materia.material.sheetmetal.SheetDiagnosis;

/** Independent contact construction and released-angle checks for the assumed process model. */
class SheetProcessSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, tolerance:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) <= tolerance, label + ": " + actual + " != " + expected);
  }
  static function diagnosis(code:String, action:() -> Void):Void {
    checks++;
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }

  // Recover the common tangent angle from circle-centre geometry, then solve depth numerically.
  // The inner sheet circle and punch circle touch at their lowest point for a radius bend.
  static function contactAngle(depth:Float, thickness:Float, radius:Float, tooling:ProcessTooling):Float {
    final height = tooling.shoulderRadius + radius - depth;
    final halfWidth = tooling.vWidth / 2;
    final distance = Math.sqrt(halfWidth * halfWidth + height * height);
    return 2 * (Math.asin((radius + thickness + tooling.shoulderRadius) / distance) - Math.atan2(height, halfWidth));
  }
  static function numericDepth(thickness:Float, radius:Float, tooling:ProcessTooling, angle:Float):Float {
    var low = -thickness;
    var high = tooling.vWidth * 20;
    for (_ in 0...90) {
      final middle = (low + high) / 2;
      if (contactAngle(middle, thickness, radius, tooling) < angle) low = middle;
      else high = middle;
    }
    return (low + high) / 2;
  }

  public static function run():Int {
    final steel = SheetMaterial("material-a", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      mechanical: {
        uts: 400,
        yield: 250,
        youngs: 205000
      }
    });
    final aluminium = SheetMaterial("material-b", 1, {
      kFactors: KFactorTable([0], [0.4]),
      mechanical: {
        uts: 228,
        yield: 193,
        youngs: 70000
      }
    });
    final process:BendProcess = AirBending();
    near(AirBending.defaultOpening(1.5), 12, 1e-12, "thin-stock default die opening");
    diagnosis("sheet.no-default-tooling", () -> {
      AirBending.defaultOpening(4);
    });
    diagnosis("sheet.invalid-die-opening", () -> {
      AirBending.minimumFlange(0);
    });
    for (opening in [8.0, 12.0, 16.0]) {
      final tooling = ProcessTooling("acute-punch", "v" + opening, 0.5, Math.PI / 6, opening, Math.PI / 6, 0.5);
      final result = process.predict(steel, tooling, Math.PI / 2, 120);
      near(result.innerRadius, 0.16 * opening * 400 / 410, 1e-10, "natural final radius");
      near(result.force, 650 * 1.5 * 1.5 * 0.120 / opening * 400 / 450, 1e-10, "kN and length conversion");
      near(result.minimumFlange, 0.7 * opening, 1e-12, "assumed 90-degree minimum flange");
      check(result.recommendedOpening == (opening >= 9 && opening <= 18), "recommended V/T range");
      check(!result.radiusBend && result.overbend > 0, "natural bend has positive springback compensation");
      final mechanical = steel.mechanical;
      if (mechanical == null) throw "missing steel properties";
      near(AirBending.unloadRadius(result.loadedRadius, steel.thickness, mechanical),
        result.innerRadius,
        1e-10,
        "radius recovery");
      // The K table's neutral fibre (0.38T for material A) keeps its length through springback.
      final neutral = 0.38 * steel.thickness;
      near(steel.neutralOffset(result.innerRadius), neutral, 1e-12, "process uses the stock's K table");
      final released = result.loadedAngle * (result.loadedRadius + neutral) / (result.innerRadius + neutral);
      near(released, Math.PI / 2, 1e-10, "loaded angle releases to target");
      near(BendDimensions.allowance(steel, result.innerRadius, Math.PI / 2),
        result.loadedAngle * (result.loadedRadius + neutral),
        1e-10,
        "loaded stroke conserves the developed neutral length");
      final length = result.loadedAngle * (result.loadedRadius + neutral);
      near(AirBending.releasedAngle(result.loadedAngle, length, neutral, steel.thickness, mechanical),
        Math.PI / 2,
        1e-9,
        "springback releases the predicted loaded angle to its target");
      near(AirBending.releasedAngle(-result.loadedAngle, length, neutral, steel.thickness, mechanical),
        -Math.PI / 2,
        1e-9,
        "springback keeps the bend direction");
      near(AirBending.releasedAngle(0, length, neutral, steel.thickness, mechanical), 0, 0, "a flat strip stays flat");
      near(AirBending.releasedAngle(length / (10000 + neutral), length, neutral, steel.thickness, mechanical),
        0,
        0,
        "a bend inside the elastic boundary recovers flat");
      final down = process.predict(steel, tooling, -Math.PI / 2, 120);
      near(down.loadedAngle, -result.loadedAngle, 1e-12, "down loaded angle");
      near(down.depth, result.depth, 1e-12, "bend sign does not alter press depth");
      near(down.innerRadius, result.innerRadius, 1e-12, "bend sign does not alter the released radius");
      final longer = process.predict(steel, tooling, Math.PI / 2, 240);
      near(longer.force, 2 * result.force, 1e-12, "force follows effective bend length");
    }
    final steelMechanical = steel.mechanical;
    if (steelMechanical == null) throw "missing steel";
    final aluminiumMechanical = aluminium.mechanical;
    if (aluminiumMechanical == null) throw "missing aluminium";
    final steelLoaded = AirBending.loadRadius(2 * steel.thickness, steel.thickness, steelMechanical);
    final aluminiumLoaded = AirBending.loadRadius(2 * aluminium.thickness, aluminium.thickness, aluminiumMechanical);
    final steelAngle = Math.PI / 2 * 2.5 * steel.thickness / (steelLoaded + steel.thickness / 2);
    final aluminiumAngle = Math.PI / 2 * 2.5 * aluminium.thickness / (aluminiumLoaded + aluminium.thickness / 2);
    check(aluminiumAngle > steelAngle, "material B needs more overbend at the same final R/T");
    final broadRadius = AirBending.loadRadius(1000, 1, aluminiumMechanical);
    near(AirBending.unloadRadius(broadRadius, 1, aluminiumMechanical),
      1000,
      1e-8,
      "final radius beyond loaded branch still has a physical inverse");
    final ratio = 2 * steelMechanical.yield / (steelMechanical.youngs * 1.5);
    near(AirBending.unloadRadius(2, 1.5, steelMechanical),
      2 / (4 * ratio * ratio * ratio - 3 * ratio + 1),
      1e-12,
      "published cubic radius relation");
    for (thickness in [0.5, 1.5, 2.0]) {
      for (radius in [0.8, 1.5, 2.5]) {
        final tooling = ProcessTooling("acute", "v16", 0.5, Math.PI / 9, 16, Math.PI / 9, 0.5);
        for (degrees in 20...151) {
          final angle = degrees * Math.PI / 180;
          near(AirBending.depth(thickness, radius, tooling, angle),
            numericDepth(thickness, radius, tooling, angle),
            0.001,
            "three-circle depth");
        }
        near(AirBending.depth(thickness, radius, tooling, 0), -thickness, 1e-12, "flat sheet contact above die top");
      }
    }
    final largeTip = ProcessTooling("radius-punch", "v16", 3, Math.PI / 6, 16, Math.PI / 6, 0.5);
    final radiusBend = process.predict(steel, largeTip, Math.PI / 2, 120);
    check(radiusBend.radiusBend, "large punch radius is reported");
    near(radiusBend.loadedRadius, 3, 1e-12, "loaded material respects punch radius");
    check(radiusBend.innerRadius > 3, "radius bend relaxes beyond its punch radius");
    final rightAngleTools = ProcessTooling("90-punch", "90-die", 0.5, Math.PI / 2, 12, Math.PI / 2, 0.5);
    diagnosis("sheet.tool-angle-limit", () -> {
      process.predict(steel, rightAngleTools, Math.PI / 2, 120);
    });
    diagnosis("sheet.no-mechanical-data", () -> {
      process.predict(SheetMaterial("visual", 1), largeTip, 1, 100);
    });
    diagnosis("sheet.invalid-process-angle", () -> {
      process.predict(steel, largeTip, 0, 100);
    });
    diagnosis("sheet.invalid-bend-length", () -> {
      process.predict(steel, largeTip, 1, -1);
    });
    diagnosis("sheet.invalid-process-tooling", () -> {
      ProcessTooling("p", "d", 0.5, 1, 0, 1, 0.5);
    });
    final alumMech = aluminiumMechanical;
    diagnosis("sheet.springback-domain", () -> {
      AirBending.unloadRadius(1000, 1, alumMech);
    });
    diagnosis("sheet.invalid-springback-input", () -> {
      AirBending.releasedAngle(Math.NaN, 10, 0.5, 1, alumMech);
    });
    diagnosis("sheet.tool-contact-limit", () -> {
      AirBending.depth(2, 8, largeTip, 1);
    });
    final calibratedTools = ProcessTooling("acute", "v12", 0.5, Math.PI / 6, 12, Math.PI / 6, 0.5);
    final entry = CalibrationEntry({
      lot: "lot-a",
      thickness: 1.5,
      punchId: "acute",
      dieId: "v12",
      firstAngle: 1,
      lastAngle: 2,
      depthOffset: 0.125,
      innerRadius: 2
    });
    final rows = [entry];
    final table = CalibrationTable(rows);
    rows.pop();
    check(table.entries().length == 1, "calibration owns its input array");
    check(table.find("lot-a", 1.5, calibratedTools, 1) == entry, "lower band endpoint included");
    check(table.find("lot-a", 1.5, calibratedTools, 2) == null, "upper band endpoint excluded");
    check(table.find("lot-a", 1.5, calibratedTools, -1.5) == entry, "calibration bands use bend magnitude");
    check(table.find("lot-b", 1.5, calibratedTools, 1.5) == null, "another lot has no correction");
    check(table.find("lot-a", 1.500001, calibratedTools, 1.5) == null, "thickness matching does not guess");
    check(table.find("lot-a", 1.5, largeTip, 1.5) == null, "another tooling pair has no correction");
    final measuredProcess:BendProcess = AirBending(table);
    final measured = measuredProcess.predict(steel, calibratedTools, Math.PI / 2, 120, "lot-a");
    check(measured.calibrated, "prediction reports measured correction");
    near(measured.innerRadius, 2, 1e-12, "measured radius overrides analytic radius");
    near(measured.depth,
      AirBending.depth(1.5, measured.loadedRadius, calibratedTools, measured.loadedAngle) + 0.125,
      1e-12,
      "depth correction applies after measured-radius reconstruction");
    near(measured.depthOffset, 0.125, 1e-12, "depth correction remains explicit");
    near(BendDimensions.allowance(steel, measured.innerRadius, Math.PI / 2),
      Math.PI / 2 * (2 + 0.38 * 1.5),
      1e-12,
      "measured radius changes development");
    final unmeasured = measuredProcess.predict(steel, calibratedTools, Math.PI / 2, 120);
    check(!unmeasured.calibrated, "unspecified lot does not inherit a calibration");
    near(unmeasured.depth, unmeasured.analyticDepth, 1e-12, "uncalibrated depth is analytic");
    final adjacent = CalibrationEntry({
      lot: "lot-a",
      thickness: 1.5,
      punchId: "acute",
      dieId: "v12",
      firstAngle: 2,
      lastAngle: 2.5,
      depthOffset: -0.1,
      innerRadius: 2.1
    });
    final adjacentTable = CalibrationTable([entry, adjacent]);
    check(adjacentTable.find("lot-a", 1.5, calibratedTools, 2) == adjacent, "adjacent bands meet without ambiguity");
    diagnosis("sheet.ambiguous-calibration", () -> {
      CalibrationTable([entry, entry]);
    });
    diagnosis("sheet.invalid-calibration", () -> {
      CalibrationEntry({
        lot: "lot-a",
        thickness: 1.5,
        punchId: "p",
        dieId: "d",
        firstAngle: 2,
        lastAngle: 1,
        depthOffset: 0,
        innerRadius: 2
      });
    });
    diagnosis("sheet.invalid-calibration-key", () -> {
      table.find("", 1.5, calibratedTools, 1.5);
    });
    final impossible = AirBending(CalibrationTable([CalibrationEntry({
      lot: "lot-a",
      thickness: 1.5,
      punchId: "radius-punch",
      dieId: "v16",
      firstAngle: 1,
      lastAngle: 2,
      depthOffset: 0,
      innerRadius: 2
    })]));
    diagnosis("sheet.calibration-tool-radius", () -> {
      impossible.predict(steel, largeTip, Math.PI / 2, 120, "lot-a");
    });
    return checks;
  }
  static function main():Void {
    trace("Sheet process smoke passed (" + run() + " assertions)");
  }
}

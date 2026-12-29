import materia.cad.sheetmetal.BendDimensions;
import materia.cad.sheetmetal.LengthSpec;
import materia.cad.sheetmetal.SheetMaterial;
import materia.material.sheetmetal.KFactorTable;
import materia.material.sheetmetal.SheetDiagnosis;

/** Sheet graph and development checks; core dimension checks do not allocate native geometry. */
import std.test.Shards;

class SheetMetalSmoke {
  static var assertions:Int = 0;

  static function near(actual:Float, expected:Float, label:String, tolerance:Float = 1e-9):Void {
    assertions++;
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > tolerance) {
      throw label + ": expected " + expected + ", got " + actual;
    }
  }

  static function diagnosis(code:String, action:() -> Void):Void {
    assertions++;
    try {
      action();
    } catch (error:Exception) {
      if ((error is SheetDiagnosis)) {
        final failure = error as? SheetDiagnosis;
        if (failure == null) throw "unexpected error type";
        if (failure.code == code) return;
      }
      throw "Expected " + code + ", got " + '$error';
    }
    throw "Expected " + code;
  }

  public static function shapeOf(feature:materia.cad.parametric.Feature):materia.cad.Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected evaluated shape";
    return shape;
  }

  public static function docOf(feature:materia.cad.parametric.Feature):materia.cad.parametric.Document {
    final doc = feature.document;
    if (doc == null) throw "expected attached document";
    return doc;
  }

  static function runCore():Void {
    assertions = 0;
    final table = KFactorTable([0, 1, 2], [0.3, 0.38, 0.5]);
    final din = KFactorTable([0, 1, 2], [0.6, 0.76, 1], true);
    for (ratio in [0.0, 0.5, 1.0, 1.5, 2.0, 5.0]) near(din.at(ratio), table.at(ratio), "DIN input halves to ANSI");
    near(table.at(0.5), 0.34, "interpolation");
    near(table.at(5), 0.5, "upper clamp");
    near(table.at(0), 0.3, "lower clamp");
    final ratios = [0.0, 2.0];
    final factors = [0.3, 0.5];
    final isolated = KFactorTable(ratios, factors);
    ratios[1] = 4;
    factors[0] = 0;
    near(isolated.at(1), 0.4, "table owns its input values");
    final rule = KFactorTable([0], [0.38]);
    // Hand-computed for T=2, R=1.64, K=.38.
    final dimensionStock = SheetMaterial("dimension-stock", 2, {kFactors: rule});
    final angles = [Math.PI / 6, Math.PI / 2, 3 * Math.PI / 4];
    final allowances = [1.2566370614359172, 3.7699111843077517, 5.654866776461628];
    final setbacks = [0.975335060448, 3.64, 8.787737366];
    for (i in 0...angles.length) {
      near(BendDimensions.allowance(dimensionStock, 1.64, angles[i]), allowances[i], "allowance");
      near(BendDimensions.allowance(dimensionStock, 1.64, -angles[i]), allowances[i], "down allowance");
      near(BendDimensions.outsideSetback(2, 1.64, angles[i]), setbacks[i], "setback", 1e-8);
      near(BendDimensions.deduction(dimensionStock, 1.64, angles[i]),
        2 * setbacks[i] - allowances[i],
        "deduction",
        2e-8);
    }
    near(BendDimensions.leg(51.76, LengthSpec.OuterSharp, 2, 1.64, Math.PI / 2), 48.12, "published flange");
    near(48.12 + BendDimensions.allowance(dimensionStock, 1.64, Math.PI / 2) / 2,
      50,
      "published mould-line distance",
      0.01);
    near(BendDimensions.leg(12, LengthSpec.Tangential, 2, 1.64, 3 * Math.PI / 4), 8.36, "obtuse tangential length");
    near(BendDimensions.leg(12, LengthSpec.OuterSharp, 2, 1.64, 3 * Math.PI / 4),
      3.212262632961934,
      "obtuse sharp length");
    near(BendDimensions.leg(10, LengthSpec.InnerSharp, 2, 1.64, -Math.PI / 2), 8.36, "down inner sharp length");
    near(BendDimensions.leg(10, LengthSpec.Leg, 2, 1.64, Math.PI), 10, "hem straight length");
    final stock = SheetMaterial("steel", 1.5, {kFactors: rule, mechanical: {uts: 400, yield: 250, youngs: 205000}});
    near(stock.thickness, 1.5, "sheet stock thickness");
    final mechanical = stock.mechanical;
    if (mechanical == null) throw "missing test mechanical data";
    near(mechanical.youngs, 205000, "modulus in MPa");
    diagnosis("sheet.no-k-table", () -> {
      BendDimensions.allowance(SheetMaterial("no-rule", 2), 1, 1);
    });
    diagnosis("sheet.sharp-length-angle", () -> {
      BendDimensions.leg(10, LengthSpec.InnerSharp, 2, 1, Math.PI);
    });
    diagnosis("sheet.invalid-k-table", () -> {
      KFactorTable([1, 1], [0.3, 0.4]);
    });
    diagnosis("sheet.invalid-k-table", () -> {
      KFactorTable([0], [0.6]);
    });
    diagnosis("sheet.invalid-thickness", () -> {
      BendDimensions.allowance(SheetMaterial("bad-thickness", 0, {kFactors: rule}), 1, 1);
    });
    diagnosis("sheet.invalid-radius", () -> {
      BendDimensions.allowance(dimensionStock, -1, 1);
    });
    diagnosis("sheet.invalid-angle", () -> {
      BendDimensions.allowance(dimensionStock, 1, Math.NaN);
    });
    diagnosis("sheet.invalid-flange-length", () -> {
      BendDimensions.leg(1, LengthSpec.OuterSharp, 2, 1, Math.PI / 2);
    });
    diagnosis("sheet.invalid-k-table", () -> {
      KFactorTable([], []);
    });
    diagnosis("sheet.invalid-radius-ratio", () -> {
      table.at(-1);
    });
    diagnosis("sheet.invalid-mechanical-data", () -> {
      SheetMaterial("bad", 1, {kFactors: rule, mechanical: {uts: 200, yield: 300, youngs: 70000}});
    });
    diagnosis("sheet.invalid-grain", () -> {
      SheetMaterial("bad-grain", 1, {kFactors: rule, grainAngle: Math.NaN});
    });
  }

  public static function runAll():Void {
    runCore();
    assertions += SheetCoreSmoke.run();
    assertions += SheetDefinitionSmoke.run();
    assertions += SheetSolidSmoke.run();
    assertions += SheetFeatureStagingSmoke.run();
    assertions += SheetBaseSmoke.run();
    assertions += SheetEdgeSmoke.run();
    assertions += SheetFlangeGeometrySmoke.run();
    assertions += SheetFlangeSmoke.run();
    assertions += SheetOutlineBooleanSmoke.run();
    assertions += SheetReliefSmoke.run();
    assertions += SheetHemSmoke.run();
    assertions += SheetRipSmoke.run();
    assertions += SheetCutSmoke.run();
    assertions += SheetBendCutSmoke.run();
    assertions += SheetFlatPatternSmoke.run();
    assertions += SheetDrawingSmoke.run();
    assertions += SheetBoundaryOriginSmoke.run();
    assertions += SheetChecksSmoke.run();
    assertions += SheetAncestorSmoke.run();
    assertions += SheetProcessSmoke.run();
    assertions += SheetProcessRuleSmoke.run();
    assertions += SheetStrokeSmoke.run();
    assertions += SheetCornerGeometrySmoke.run();
    assertions += SheetCornerReliefSmoke.run();
    assertions += SheetCornerSmoke.run();
    assertions += SheetCornerFeatureSmoke.run();
    assertions += SheetNamedEdgeSmoke.run();
    assertions += SheetHolesSmoke.run();
    trace("Sheet metal smoke passed (" + assertions + " assertions)");
  }

  static function main():Void {
    runCore();
    // Each smoke is a group: "-- --only SheetHemSmoke", "-- --list", "-- --keep-going" (std.test.Shards).
    final everything = Shards.run([{name: "SheetCoreSmoke", run: () -> {
      assertions += SheetCoreSmoke.run();
    }
    },
      {name: "SheetDefinitionSmoke", run: () -> {
        assertions += SheetDefinitionSmoke.run();
      }
    },
      {name: "SheetSolidSmoke", run: () -> {
        assertions += SheetSolidSmoke.run();
      }
    },
      {name: "SheetFeatureStagingSmoke", run: () -> {
        assertions += SheetFeatureStagingSmoke.run();
      }
    },
      {name: "SheetBaseSmoke", run: () -> {
        assertions += SheetBaseSmoke.run();
      }
    },
      {name: "SheetEdgeSmoke", run: () -> {
        assertions += SheetEdgeSmoke.run();
      }
    },
      {name: "SheetFlangeGeometrySmoke", run: () -> {
        assertions += SheetFlangeGeometrySmoke.run();
      }
    },
      {name: "SheetFlangeSmoke", run: () -> {
        assertions += SheetFlangeSmoke.run();
      }
    },
      {name: "SheetOutlineBooleanSmoke", run: () -> {
        assertions += SheetOutlineBooleanSmoke.run();
      }
    },
      {name: "SheetReliefSmoke", run: () -> {
        assertions += SheetReliefSmoke.run();
      }
    },
      {name: "SheetHemSmoke", run: () -> {
        assertions += SheetHemSmoke.run();
      }
    },
      {name: "SheetRipSmoke", run: () -> {
        assertions += SheetRipSmoke.run();
      }
    },
      {name: "SheetCutSmoke", run: () -> {
        assertions += SheetCutSmoke.run();
      }
    },
      {name: "SheetBendCutSmoke", run: () -> {
        assertions += SheetBendCutSmoke.run();
      }
    },
      {name: "SheetFlatPatternSmoke", run: () -> {
        assertions += SheetFlatPatternSmoke.run();
      }
    },
      {name: "SheetDrawingSmoke", run: () -> {
        assertions += SheetDrawingSmoke.run();
      }
    },
      {name: "SheetBoundaryOriginSmoke", run: () -> {
        assertions += SheetBoundaryOriginSmoke.run();
      }
    },
      {name: "SheetChecksSmoke", run: () -> {
        assertions += SheetChecksSmoke.run();
      }
    },
      {name: "SheetAncestorSmoke", run: () -> {
        assertions += SheetAncestorSmoke.run();
      }
    },
      {name: "SheetProcessSmoke", run: () -> {
        assertions += SheetProcessSmoke.run();
      }
    },
      {name: "SheetProcessRuleSmoke", run: () -> {
        assertions += SheetProcessRuleSmoke.run();
      }
    },
      {name: "SheetStrokeSmoke", run: () -> {
        assertions += SheetStrokeSmoke.run();
      }
    },
      {name: "SheetCornerGeometrySmoke", run: () -> {
        assertions += SheetCornerGeometrySmoke.run();
      }
    },
      {name: "SheetCornerReliefSmoke", run: () -> {
        assertions += SheetCornerReliefSmoke.run();
      }
    },
      {name: "SheetCornerSmoke", run: () -> {
        assertions += SheetCornerSmoke.run();
      }
    },
      {name: "SheetCornerFeatureSmoke", run: () -> {
        assertions += SheetCornerFeatureSmoke.run();
      }
    },
      {name: "SheetNamedEdgeSmoke", run: () -> {
        assertions += SheetNamedEdgeSmoke.run();
      }
    },
      {name: "SheetHolesSmoke", run: () -> {
        assertions += SheetHolesSmoke.run();
      }
    }]);
    trace((everything ? "Sheet metal smoke passed (" : "Selected sheet metal groups passed (") + assertions
      + " assertions)");
  }
}

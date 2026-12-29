package materia.cad.sheetmetal;

import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.material.MaterialDef;
import materia.material.MaterialDef.MaterialMechanical;
import materia.material.MaterialLibrary;
import materia.material.sheetmetal.KFactorTable;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.material.sheetmetal.SheetMechanical;

/** Optional bend, process, strength, radius-ratio, and grain parameters for `SheetMaterial`. */
typedef SheetMaterialOptions = {
  ?kFactors:KFactorTable,
  ?process:ProcessBendRule,
  ?mechanical:MaterialMechanical,
  ?defaultRadiusRatio:Float,
  ?minRadiusRatio:Float,
  ?grainAngle:Float
}

/**
 * Sheet stock. The K table places the neutral axis for every bend (development); an optional
 * bend process supplies the inner radius its tooling produces (SM-D3, SM-D8). Strength data is
 * optional until a process needs it.
 */
class SheetMaterial {
  /** Neutral-axis position by R/T; a sheet cannot be developed without it. */
  public final kFactors:Null<KFactorTable>;
  /** Tooling and calibration that set air-bend radii; null when radii are authored. */
  public final process:Null<ProcessBendRule>;
  final mechanicalData:Null<SheetMechanical>;
  public var mechanical:Null<MaterialMechanical> {
    get {
      final data = mechanicalData;
      return data == null ? null : {uts: data.uts, yield: data.yield, youngs: data.youngs};
    }
  }
  public final defaultRadiusRatio:Null<Float>;
  public final minRadiusRatio:Null<Float>;
  /** Undirected rolling axis in the root wall frame, radians modulo pi. */
  public final grainAngle:Null<Float>;

  /** Copy library defaults into authored stock; rolling direction belongs to the part's root frame. */
  public static function fromDefinition(definition:MaterialDef, thickness:Float, ?grainAngle:Float):SheetMaterial {
    MaterialLibrary.validateSheetProperties(definition);
    final defaults = definition.sheet;
    if (defaults == null) {
      throw SheetDiagnosis("sheet.not-sheet-material",
        "Material has no sheet development defaults",
        [definition.id]);
    }
    if (defaults.grain && grainAngle == null) {
      throw SheetDiagnosis("sheet.no-grain-direction",
        "Choose the rolling direction in the root wall frame",
        [definition.id]);
    }
    if (!defaults.grain && grainAngle != null) {
      throw SheetDiagnosis("sheet.material-has-no-grain",
        "Material has no rolling-direction constraint",
        [definition.id]);
    }
    final properties = definition.mechanical;
    final mechanical:Null<MaterialMechanical> = properties == null ? null : {
      uts: properties.uts,
      yield: properties.yield,
      youngs: properties.youngs
    };
    return SheetMaterial(definition.id,
      thickness,
      {
        kFactors: KFactorTable([for (row in defaults.kFactorTable) row.ratio],
          [for (row in defaults.kFactorTable) row.k]),
        mechanical: mechanical,
        defaultRadiusRatio: defaults.defaultRadiusRatio,
        minRadiusRatio: defaults.minRadiusRatio,
        grainAngle: grainAngle
      });
  }

  public function new(public final id:String,
      public final thickness:Float,
      ?options:SheetMaterialOptions) {
    final kFactors = options?.kFactors;
    final process = options?.process;
    final mechanical = options?.mechanical;
    final defaultRadiusRatio = options?.defaultRadiusRatio;
    final minRadiusRatio = options?.minRadiusRatio;
    final grainAngle = options?.grainAngle;
    BendDimensions.validate(thickness, 0, 0);
    if (id == null || id == "") {
      throw SheetDiagnosis("sheet.invalid-material",
        "A material needs an identity");
    }
    mechanicalData = mechanical == null ? null : SheetMechanical(mechanical.uts, mechanical.yield,
      mechanical.youngs);
    this.kFactors = kFactors;
    this.process = process;
    if ((defaultRadiusRatio != null && (!Math.isFinite(defaultRadiusRatio) || defaultRadiusRatio < 0))
      || (minRadiusRatio != null && (!Math.isFinite(minRadiusRatio) || minRadiusRatio < 0)) || (defaultRadiusRatio
      != null && minRadiusRatio != null && defaultRadiusRatio < minRadiusRatio)) {
      throw SheetDiagnosis("sheet.invalid-material-radius",
        "Radius ratios must be finite and nonnegative, with default no smaller than minimum");
    }
    this.defaultRadiusRatio = defaultRadiusRatio;
    this.minRadiusRatio = minRadiusRatio;
    if (grainAngle == null) {
      this.grainAngle = null;
    }
    else {
      if (!Math.isFinite(grainAngle)) {
        throw SheetDiagnosis("sheet.invalid-grain",
          "Grain angle must be finite radians",
          [id]);
      }
      final angle = grainAngle % Math.PI;
      this.grainAngle = angle < 0 ? angle + Math.PI : angle;
    }
  }
  /** The same stock bent by `process` (null: radii authored again). */
  public function withProcess(process:Null<ProcessBendRule>):SheetMaterial {
    return SheetMaterial(id, thickness, {
      kFactors: kFactors,
      process: process,
      mechanical: mechanical,
      defaultRadiusRatio: defaultRadiusRatio,
      minRadiusRatio: minRadiusRatio,
      grainAngle: grainAngle
    });
  }
  /** The same stock at another thickness. */
  public function withThickness(thickness:Float):SheetMaterial {
    return SheetMaterial(id, thickness, {
      kFactors: kFactors,
      process: process,
      mechanical: mechanical,
      defaultRadiusRatio: defaultRadiusRatio,
      minRadiusRatio: minRadiusRatio,
      grainAngle: grainAngle
    });
  }
  /** Neutral-axis offset from the inner surface, `K(R/T)·T` mm, for inner radius `radius`. */
  public function neutralOffset(radius:Float):Float {
    final table = kFactors;
    if (table == null) throw SheetDiagnosis("sheet.no-k-table", "Choose a K table before developing a sheet", [id]);
    return table.at(radius / thickness) * thickness;
  }
  /** Air bends below a half turn take their radius from the process; hems and closed bends are authored. */
  public function processRadiusApplies(angle:Float):Bool {
    return process != null && angle != 0 && Math.abs(angle) < Math.PI;
  }
  /** Inner radius for a new bend of signed `angle`: the process's for an air bend, else the authored ratio. */
  public function defaultRadius(angle:Float):Float {
    final setup = process;
    if (setup != null && processRadiusApplies(angle)) return setup.innerRadius(this, angle);
    if (defaultRadiusRatio == null) {
      throw SheetDiagnosis("sheet.no-default-radius",
        "Material has no default bend radius; choose a radius explicitly",
        [id]);
    }
    return thickness * defaultRadiusRatio;
  }
}

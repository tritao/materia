package cadkit.sheetmetal;

import cadkit.sheetmetal.process.ProcessBendRule;
import materia.project.MaterialDef;
import materia.project.MaterialDef.MaterialMechanical;
import materia.project.MaterialLibrary;

/**
 * Sheet stock. The K table places the neutral axis for every bend (development); an optional
 * bend process supplies the inner radius its tooling produces (SM-D3, SM-D8). Strength data is
 * optional until a process needs it.
 */
class SheetMaterial {
	public final id:String;
	public final thickness:Float;
	/** Neutral-axis position by R/T; a sheet cannot be developed without it. */
	public final kFactors:Null<KFactorTable>;
	/** Tooling and calibration that set air-bend radii; null when radii are authored. */
	public final process:Null<ProcessBendRule>;
	final mechanicalData:Null<MaterialMechanical>;
	public var mechanical(get, never):Null<MaterialMechanical>;
	public final defaultRadiusRatio:Null<Float>;
	public final minRadiusRatio:Null<Float>;
	/** Undirected rolling axis in the root wall frame, radians modulo pi. */
	public final grainAngle:Null<Float>;

	/** Copy library defaults into authored stock; rolling direction belongs to the part's root frame. */
	public static function fromDefinition(definition:MaterialDef, thickness:Float, ?grainAngle:Float):SheetMaterial {
		MaterialLibrary.validateSheetProperties(definition);
		var defaults = definition.sheet;
		if (defaults == null)
			throw new SheetDiagnosis("sheet.not-sheet-material", "Material has no sheet development defaults", [definition.id]);
		if (defaults.grain && grainAngle == null)
			throw new SheetDiagnosis("sheet.no-grain-direction", "Choose the rolling direction in the root wall frame", [definition.id]);
		if (!defaults.grain && grainAngle != null)
			throw new SheetDiagnosis("sheet.material-has-no-grain", "Material has no rolling-direction constraint", [definition.id]);
		var properties = definition.mechanical;
		var mechanical:Null<MaterialMechanical> = properties == null ? null
			: {uts: properties.uts, yield: properties.yield, youngs: properties.youngs};
		return new SheetMaterial(definition.id, thickness,
			new KFactorTable([for (row in defaults.kFactorTable) row.ratio], [for (row in defaults.kFactorTable) row.k]),
			null, mechanical, defaults.defaultRadiusRatio, defaults.minRadiusRatio, grainAngle);
	}

	public function new(id:String, thickness:Float, ?kFactors:KFactorTable, ?process:ProcessBendRule,
		?mechanical:MaterialMechanical, ?defaultRadiusRatio:Float, ?minRadiusRatio:Float, ?grainAngle:Float) {
		BendDimensions.validate(thickness, 0, 0);
		if (id == null || id.length == 0)
			throw new SheetDiagnosis("sheet.invalid-material", "A material needs an identity");
		if (mechanical != null) {
			if (!Math.isFinite(mechanical.uts) || !Math.isFinite(mechanical.yield) || !Math.isFinite(mechanical.youngs)
				|| mechanical.uts <= 0 || mechanical.yield <= 0 || mechanical.youngs <= mechanical.yield || mechanical.yield > mechanical.uts)
				throw new SheetDiagnosis("sheet.invalid-mechanical-data", "Strengths must be positive MPa, with yield no greater than UTS and elastic modulus above yield");
			this.mechanicalData = {uts: mechanical.uts, yield: mechanical.yield, youngs: mechanical.youngs};
		} else
			this.mechanicalData = null;
		this.id = id;
		this.thickness = thickness;
		this.kFactors = kFactors;
		this.process = process;
		if ((defaultRadiusRatio != null && (!Math.isFinite(defaultRadiusRatio) || defaultRadiusRatio < 0))
			|| (minRadiusRatio != null && (!Math.isFinite(minRadiusRatio) || minRadiusRatio < 0))
			|| (defaultRadiusRatio != null && minRadiusRatio != null && defaultRadiusRatio < minRadiusRatio))
			throw new SheetDiagnosis("sheet.invalid-material-radius", "Radius ratios must be finite and nonnegative, with default no smaller than minimum");
		this.defaultRadiusRatio = defaultRadiusRatio;
		this.minRadiusRatio = minRadiusRatio;
		if (grainAngle == null) this.grainAngle = null;
		else {
			if (!Math.isFinite(grainAngle)) throw new SheetDiagnosis("sheet.invalid-grain", "Grain angle must be finite radians", [id]);
			var angle = grainAngle % Math.PI; this.grainAngle = angle < 0 ? angle + Math.PI : angle;
		}
	}
	/** Strength data is plain wire data; return a copy so callers cannot alter authored stock. */
	function get_mechanical():Null<MaterialMechanical> {
		var data = mechanicalData;
		return data == null ? null : {uts: data.uts, yield: data.yield, youngs: data.youngs};
	}
	/** The same stock bent by `process` (null: radii authored again). */
	public function withProcess(process:Null<ProcessBendRule>):SheetMaterial {
		return new SheetMaterial(id, thickness, kFactors, process, mechanicalData, defaultRadiusRatio, minRadiusRatio, grainAngle);
	}
	/** The same stock at another thickness. */
	public function withThickness(thickness:Float):SheetMaterial {
		return new SheetMaterial(id, thickness, kFactors, process, mechanicalData, defaultRadiusRatio, minRadiusRatio, grainAngle);
	}
	/** Neutral-axis offset from the inner surface, `K(R/T)·T` mm, for inner radius `radius`. */
	public function neutralOffset(radius:Float):Float {
		var table = kFactors;
		if (table == null)
			throw new SheetDiagnosis("sheet.no-k-table", "Choose a K table before developing a sheet", [id]);
		return table.at(radius / thickness) * thickness;
	}
	/** Air bends below a half turn take their radius from the process; hems and closed bends are authored. */
	public function processRadiusApplies(angle:Float):Bool {
		return process != null && angle != 0 && Math.abs(angle) < Math.PI;
	}
	/** Inner radius for a new bend of signed `angle`: the process's for an air bend, else the authored ratio. */
	public function defaultRadius(angle:Float):Float {
		var setup = process;
		if (setup != null && processRadiusApplies(angle)) return setup.innerRadius(this, angle);
		if (defaultRadiusRatio == null)
			throw new SheetDiagnosis("sheet.no-default-radius", "Material has no default bend radius; choose a radius explicitly", [id]);
		return thickness * defaultRadiusRatio;
	}
}

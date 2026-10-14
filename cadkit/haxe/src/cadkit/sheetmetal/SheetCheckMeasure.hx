package cadkit.sheetmetal;

/** Finding measurements carry their units and the rule they were compared with. */
enum SheetCheckMeasure {
	DistanceMm(actual:Float, minimum:Float);
	AngleRadians(actual:Float, minimum:Float);
	AreaMm2(overlap:Float);
	InteriorPoint(position:Point2);
	/** An authored dimension and the one a rule produces. */
	ExpectedMm(actual:Float, expected:Float);
	/** The named diagnosis a process gave for this bend. */
	Refusal(diagnosis:SheetDiagnosis);
}

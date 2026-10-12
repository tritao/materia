import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.BendRule;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.Point2;
import cadkit.sheetmetal.ReliefGeometry;
import cadkit.sheetmetal.ReliefType;
import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetCutGeometry;
import cadkit.sheetmetal.SheetChecks;
import cadkit.sheetmetal.SheetDefinitionCodec;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.SheetSolid;
import cadkit.sheetmetal.SheetState;
import cadkit.sheetmetal.WallOutline;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.process.CalibrationEntry;
import cadkit.sheetmetal.process.CalibrationTable;
import cadkit.sheetmetal.process.ProcessBendRule;
import cadkit.sheetmetal.process.ProcessTooling;
import materia.sheetmetal.SheetDefinition.SheetDefinitions;

/** Portable graphs retain developed material, cut seams, stock rules and folded kinematics. */
class SheetDefinitionSmoke {
	static var checks:Int = 0;
	static function check(value:Bool, label:String):Void { checks++; if (!value) throw label; }
	static function near(a:Float, b:Float, label:String):Void
		check(Math.isFinite(a) && Math.isFinite(b) && Math.abs(a - b) < 1e-5, label + ': $a != $b');
	static function vector(a:Vector, b:Vector, label:String):Void {
		near(a.x, b.x, label + " x"); near(a.y, b.y, label + " y"); near(a.z, b.z, label + " z");
	}
	static function restored(source:Sheet):Sheet
		return SheetDefinitionCodec.restore(SheetDefinitions.decode(SheetDefinitions.encode(SheetDefinitionCodec.describe(source))));
	static function compare(source:Sheet):Void {
		var copy = restored(source);
		var beforeFlat = FlatPattern.of(source), afterFlat = FlatPattern.of(copy);
		near(afterFlat.area(), beforeFlat.area(), "Developed material survives the saved graph");
		vector(afterFlat.plane.xDirection, beforeFlat.plane.xDirection, "Authored grain sets the same developed axis");
		var beforeFindings = SheetChecks.of(source).findings(), afterFindings = SheetChecks.of(copy).findings();
		check(beforeFindings.length == afterFindings.length, "Manufacturability findings survive restored cut/relief purpose");
		for (i in 0...beforeFindings.length)
			check(beforeFindings[i].code == afterFindings[i].code && beforeFindings[i].assumed == afterFindings[i].assumed,
				"The restored graph retains the same named manufacturing rules");
		check(copy.walls().length == source.walls().length && copy.bends().length == source.bends().length,
			"Graph identity counts survive");
		for (fraction in [0.0, 0.5, 1.0]) {
			var state = new SheetState();
			for (bend in source.bends()) { var applied = state.set(bend.id, bend.angle * fraction); }
			var before = source.evaluate(state), after = copy.evaluate(state);
			for (wall in source.walls()) {
				var a = before.wall(wall.id).plane, b = after.wall(wall.id).plane;
				vector(a.origin, b.origin, "Folded wall origin");
				vector(a.xDirection, b.xDirection, "Folded wall axis");
				vector(a.normal, b.normal, "Folded wall normal");
			}
			var a = SheetSolid.build(source, state);
			try {
				var b = SheetSolid.build(copy, state);
				try { near(a.volume(), b.volume(), "Actual solid material survives graph persistence"); }
				catch (error:Dynamic) { b.close(); throw error; }
				b.close();
			} catch (error:Dynamic) { a.close(); throw error; }
			a.close();
		}
		for (bend in source.bends()) {
			check(copy.isRipped(bend.id) == source.isRipped(bend.id), "Rip connectivity survives");
			near(copy.bendAllowance(copy.bend(bend.id)), source.bendAllowance(bend), "Allowance is rebuilt from restored stock");
		}
	}
	public static function run():Int {
		checks = 0;
		for (source in [SheetDemoParts.p1(), SheetDemoParts.p2(), SheetDemoParts.p3(), SheetDemoParts.p4()]) compare(source);
		var placement = new Location(new Plane(new Vector(25, -70, 11), new Vector(0, 1, 0), Vector.Z()));
		var placed = new Sheet(SheetDemoParts.materialA(), placement);
		var wall = placed.addWall(WallOutline.rectangle(40, 20));
		var circle = new WallOutline([Segment.arc(new Point2(20, 10), 2, 0, 2 * Math.PI)]);
		compare(SheetCutGeometry.apply(placed, wall.id, circle, "round-hole"));
		var source = SheetDemoParts.p1(), bend = source.bends()[0], allowance = source.bendAllowance(bend);
		var seamHole = new WallOutline([Segment.arc(new Point2(bend.edgeA.span.start.x + allowance / 2, 50), 4, 0, 2 * Math.PI)]);
		compare(SheetCutGeometry.apply(source, bend.wallA, seamHole, "seam-hole"));
		var ripped = new Sheet(SheetDemoParts.materialA());
		var ring = [for (i in 0...4) ripped.addWall(WallOutline.rectangle(10, 3))];
		var seams = [for (i in 0...4) ripped.addBend(ring[i].id, new WallEdge(1), ring[(i + 1) % 4].id,
			new WallEdge(3), Math.PI / 2, 1)];
		var rip = ripped.rip(seams[3].id); compare(ripped);
		var outline = WallOutline.rectangle(40, 20);
		var relief = ReliefGeometry.cut(outline, outline.segment(0, 1), 0, 0, Rectangular, 1, 2, "flange");
		var relieved = new Sheet(SheetDemoParts.materialA()); var reliefWall = relieved.addWall(relief); compare(relieved);
		var tooling = new ProcessTooling("acute", "v12", 0.6, Math.PI / 6, 12, Math.PI / 6, 0.5);
		var table = new CalibrationTable([new CalibrationEntry("lot-a", 1.5, "acute", "v12", 1, 2, 0.125, 2)]);
		var stock = new SheetMaterial("process-steel", 1.5, BendRule.Process(new ProcessBendRule(tooling, table, "lot-a")),
			{uts: 400, yield: 250, youngs: 205000}, null, null, 0.7);
		var calibrated = SheetDemoParts.p3(stock); compare(calibrated);
		near(restored(calibrated).material.defaultRadius(Math.PI / 2), 2, "Restored measured radius is used by the process rule");
		var allocated = SheetDemoParts.p1(); allocated.reserveIdentities(20, 40);
		var copy = restored(allocated), next = copy.addWall(WallOutline.rectangle(5, 5));
		check(next.id == 20 && copy.nextBendIdentity() == 40, "Reserved identities must not be reused after loading");
		var invalid = SheetDefinitionCodec.describe(allocated); invalid.nextWall = 1;
		var refused = false;
		try { var bad = SheetDefinitionCodec.restore(invalid); }
		catch (failure:SheetDiagnosis) { if (failure.code != "sheet.invalid-identity-state") throw failure; refused = true; }
		check(refused, "Malformed saved counters name the failed graph invariant");
		return checks;
	}
	static function main():Void trace("Sheet definition smoke passed (" + run() + " assertions)");
}

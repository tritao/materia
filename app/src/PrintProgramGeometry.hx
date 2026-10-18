package app;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.path.Point3;
import toolpathkit.path.PrintFeature;
import toolpathkit.path.GeometryTools;
/** Immutable print bounds and source-line deposition metadata, shared by both fidelities. */
class PrintProgramGeometry {
  public static inline var STOCK_SPACING=0.0001;
  static inline var STOCK_RAYS=2000000.0;
  public function createStock(center:Array<Float>,filament:Float,lag:Float,spacing:Float):PrintingStock {
    var minimum=[for (axis in 0...3) low[axis]-0.001];
    var maximum=[for (axis in 0...3) high[axis]+0.001];
    return new PrintingStock(minimum,maximum,center,
      Math.max(spacing,Math.sqrt((maximum[0]-minimum[0])*(maximum[1]-minimum[1])/STOCK_RAYS)),filament,lag,featureAt);
  }
  public final low:Array<Float>;
  public final high:Array<Float>;
  var heightLines:Array<Int> = [];
  var heights:Array<Float> = [];
  var featureLines:Array<Int> = [];
  var features:Array<PrintFeature> = [];
	public function new(compiled:ToolpathProgram) {
		var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, 0.0];
		var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, 0.0];
		var depositing = false, width = 0.0, height = 0.0;
		heightLines = []; heights = []; featureLines = []; features = [];
		function include(point:Point3):Void {
			low[0] = Math.min(low[0], point.x - width / 2.0); high[0] = Math.max(high[0], point.x + width / 2.0);
			low[1] = Math.min(low[1], point.y - width / 2.0); high[1] = Math.max(high[1], point.y + width / 2.0);
			high[2] = Math.max(high[2], point.z);
		}
		for (op in compiled.ops) switch op {
			case Deposit(_, beadWidth, beadHeight, provenance):
				depositing = true; width = beadWidth; height = beadHeight;
				heightLines.push(provenance.line); heights.push(beadHeight);
			case DepositOff(_): depositing = false;
			case Feature(kind, provenance): featureLines.push(provenance.line); features.push(kind);
			case Move(Cut, geometry, _, _, _) if (depositing):
				var length = GeometryTools.length(geometry);
				for (step in 0...Std.int(Math.ceil(length / 0.0005)) + 1)
					include(GeometryTools.pointAt(geometry, Math.min(length, step * 0.0005)));
			case _:
		}
		if (!(low[0] <= high[0])) { low = [0.0, 0.0, 0.0]; high = [0.001, 0.001, 0.001]; }
		this.low=low; this.high=high;
	}

	/** How many of `lines` (ascending) are at or before `line`. */
	public static function countThrough(lines:Array<Int>, line:Int):Int {
		var low = 0, high = lines.length;
		while (low < high) {
			var middle = (low + high) >> 1;
			if (lines[middle] <= line) low = middle + 1; else high = middle;
		}
		return low;
	}

	/** The feature a G-code line is printed as, or null before any is named. */
	public function featureAt(line:Int):Null<PrintFeature> {
		var count = countThrough(featureLines, line);
		return count == 0 ? null : features[count - 1];
	}

	/** The height of the bead the program lays at a G-code line: the last it set at or before it. */
	public function heightAt(line:Int,fallback:Float=0.0):Float {
		var count = countThrough(heightLines, line);
		return count == 0 ? fallback : heights[count - 1];
	}

}

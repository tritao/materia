package materia.machine.process.printing;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.PrintFeature;
import materia.toolpath.path.ToolpathProgram;

/** Immutable print bounds and source-line deposition metadata, shared by both fidelities. */
class PrintProgramGeometry {
  public static inline final STOCK_SPACING = 0.0001;
  static inline final STOCK_RAYS = 2000000.0;

  public final low:Array<Float>;
  public final high:Array<Float>;
  final heightLines:Array<Int>;
  final heights:Array<Float>;
  final featureLines:Array<Int>;
  final features:Array<PrintFeature>;

  public function new(compiled:ToolpathProgram) {
    var minBound = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, 0.0];
    var maxBound = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, 0.0];
    var depositing = false;
    var width = 0.0;
    final parsedHeightLines:Array<Int> = [];
    final parsedHeights:Array<Float> = [];
    final parsedFeatureLines:Array<Int> = [];
    final parsedFeatures:Array<PrintFeature> = [];
    function include(point:Vec3):Void {
      minBound[0] = Math.min(minBound[0], point.x - width / 2.0);
      maxBound[0] = Math.max(maxBound[0], point.x + width / 2.0);
      minBound[1] = Math.min(minBound[1], point.y - width / 2.0);
      maxBound[1] = Math.max(maxBound[1], point.y + width / 2.0);
      maxBound[2] = Math.max(maxBound[2], point.z);
    }
    for (op in compiled.ops) {
      switch op {
        case Deposit(_, beadWidth, beadHeight, provenance):
          depositing = true;
          width = beadWidth;
          parsedHeightLines.push(provenance.line);
          parsedHeights.push(beadHeight);
        case DepositOff(_):
          depositing = false;
        case Feature(kind, provenance):
          parsedFeatureLines.push(provenance.line);
          parsedFeatures.push(kind);
        case Move(Cut, geometry, _, _, _) if (depositing):
          final length = GeometryTools.length(geometry);
          for (step in 0...Math.ceil(length / 0.0005) + 1) {
            include(GeometryTools.pointAt(geometry,
              Math.min(length, step * 0.0005)));
          }
        case _:
      }
    }
    if (!(minBound[0] <= maxBound[0])) {
      minBound = [0.0, 0.0, 0.0];
      maxBound = [0.001, 0.001, 0.001];
    }
    this.low = minBound;
    this.high = maxBound;
    this.heightLines = parsedHeightLines;
    this.heights = parsedHeights;
    this.featureLines = parsedFeatureLines;
    this.features = parsedFeatures;
  }

  public function createStock(center:Array<Float>, filament:Float, lag:Float, spacing:Float):PrintingStock {
    final minimum = [for (axis in 0...3) low[axis] - 0.001];
    final maximum = [for (axis in 0...3) high[axis] + 0.001];
    return PrintingStock(minimum,
      maximum,
      center,
      Math.max(spacing, Math.sqrt((maximum[0] - minimum[0]) * (maximum[1] - minimum[1]) / STOCK_RAYS)),
      filament,
      lag,
      featureAt);
  }

  /** How many of `lines` (ascending) are at or before `line`. */
  public static function countThrough(lines:Array<Int>, line:Int):Int {
    var lo = 0;
    var hi = lines.length;
    while (lo < hi) {
      final middle = (lo + hi) >> 1;
      if (lines[middle] <= line) lo = middle + 1;
      else hi = middle;
    }
    return lo;
  }

  /** The feature a G-code line is printed as, or null before any is named. */
  public function featureAt(line:Int):Null<PrintFeature> {
    final count = countThrough(featureLines, line);
    return count == 0 ? null : features[count - 1];
  }

  /** The height of the bead the program lays at a G-code line: the last it set at or before it. */
  public function heightAt(line:Int, fallback:Float = 0.0):Float {
    final count = countThrough(heightLines, line);
    return count == 0 ? fallback : heights[count - 1];
  }
}

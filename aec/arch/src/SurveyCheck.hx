package materia.arch;

struct ControlSample {
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final measured:Float;
  public final surface:Null<Float>;
  public final delta:Null<Float>;
}

/** Independent checks of existing terrain. Absolute heights and residuals in mm. */
class SurveyCheck {
  public final samples:Array<ControlSample> = [];
  public private(set) var covered = 0;
  public private(set) var meanAbsolute:Null<Float>;
  public private(set) var maximum:Null<Float>;
  public private(set) var worst = -1;

  function new() {}

  public static function compare(data:SurveyImport):Result<SurveyCheck, String> {
    final site = data.before.building.terrain;
    if (site == null) return Err("Import a survey before checking controls");
    if (data.format != "Table" || data.rows.length == 0) return Err("Choose a table of control points");
    final scale = try Survey.sourceScale(data);
    final map = data.mapping;
    final result = SurveyCheck();
    final labels:Map<String, Bool> = [];
    final positions:Map<String, Bool> = [];
    var total = 0.0;
    var peak = -1.0;
    for (i in 0...data.rows.length) {
      final row = data.rows[i];
      final line = data.lines[i];
      final label = map[0] < 0 ? "P" + (i + 1) : row[map[0]];
      final e = try Survey.mm(row[map[1]], line, scale);
      final n = try Survey.mm(row[map[2]], line, scale);
      final z = try Survey.mm(row[map[3]], line, scale);
      final key = e + "," + n;
      if (label == "") return Err('Missing control ID on line $line');
      if (labels.exists(label) || positions.exists(key)) return Err('Duplicate control ID or position on line $line');
      labels.set(label, true);
      positions.set(key, true);
      final x = site.frame.x(e, n);
      final y = site.frame.y(e, n);
      final height = site.elevationAt(x, y);
      final delta = height == null ? null : height - z;
      result.samples.push(ControlSample(label, x, y, z, height, delta));
      if (delta == null) continue;
      result.covered++;
      final magnitude = Math.abs(delta);
      total += magnitude;
      if (magnitude > peak) {
        peak = magnitude;
        result.worst = i;
      }
    }
    if (result.covered > 0) {
      result.meanAbsolute = total / result.covered;
      result.maximum = peak;
    }
    return Ok(result);
  }

  public static function mm(value:Null<Float>):String
    return value == null ? "—" : value.roundTo(1) + " mm";

  public static function difference(value:Null<Float>):String
    return if (value == null) "No surface" else (if (Math.fround(value * 10) > 0) "+" else "") + mm(value);

  public function summary():String {
    final coverage = covered + "/" + samples.length + " covered";
    if (covered == 0) return coverage + " · Check grid, units and survey limits";
    return coverage + " · Mean |Δ| " + mm(meanAbsolute) + " · Max |Δ| " + mm(maximum) + " (" + samples[worst].label
      + ")";
  }
}

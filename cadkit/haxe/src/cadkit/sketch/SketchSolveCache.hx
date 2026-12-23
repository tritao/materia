package cadkit.sketch;


import std.text.StringBuilder;
/**
	How a part is recognised across solves (see `CachedPart`, `PartStructure`):
	its structure as a string key, and the numbers its solution depends on,
	compared exactly rather than through strings.
*/
class SketchSolveCache {
  static inline final FIELD = "\u0001";
  static inline final RECORD = "\u0002";

  static inline function appendRef(key:StringBuilder, layout:SketchLayout, id:Null<String>):Void {
    key.append(FIELD);
    if (id == null) return;
    key.append(id);
    var e = layout.entities.get(id);
    if (e != null) {
      key.append("=");
      key.append(e.kind);
      key.append(":");
      key.append(e.first);
      key.append(",");
      key.append(e.second == null ? "" : e.second);
    }
  }

  /** The part's variables in order, constraint IDs, kinds and references, and the entities they reach. */
  public static function key(layout:SketchLayout, part:SketchPart):String {
    var key = new StringBuilder();
    for (variable in part.variables) {
      key.append(layout.variableNames[variable]);
      key.append(FIELD);
    }
    key.append(RECORD);
    for (index in part.constraints) {
      var c = layout.constraintList[index];
      key.append(c.id);
      key.append(FIELD);
      key.append(c.kind);
      appendRef(key, layout, c.first);
      appendRef(key, layout, c.second);
      appendRef(key, layout, c.third);
      key.append(RECORD);
    }
    return key.toString();
  }

  /** Everything numeric a part's solution depends on besides its seed: settings, scale, dimension values, fixed positions. */
  public static function values(layout:SketchLayout, part:SketchPart):Array<Float> {
    var settings = layout.sketch.settings;
    var values = [
      settings.tolerance,
      settings.rankTolerance,
      settings.maxIterations,
      settings.initialDamping,
      layout.normalizationScale
    ];
    for (index in part.constraints) {
      var c = layout.constraintList[index];
      values.push(c.value);
      if (c.kind == "fixed") {
        var p = layout.points.get(c.first);
        if (p != null) {
          values.push(p.x);
          values.push(p.y);
        }
      }
    }
    return values;
  }

  public static function sameValues(a:Array<Float>, b:Array<Float>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) if (a[i] != b[i]) return false;
    return true;
  }
}

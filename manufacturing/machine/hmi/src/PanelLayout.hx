package materia.machine.hmi;

import materia.cad.modeling.FootprintGeometry;
/** Outer dimensions and wall/depth geometry of a panel enclosure, in millimetres. */
typedef PanelDimensions = {
  width:Float,
  height:Float,
  thickness:Float,
  wall:Float,
  caseInnerDepth:Float
}

/** Optional layout spacing rules for a panel. */
typedef PanelLayoutOptions = {
  ?edgeMargin:Float,
  ?minGap:Float
}

/**
 * A panel (a pendant face, a door panel) and what sits on it. `problems()` is the layout check: every
 * part inside the usable face with an edge margin, no two parts closer than the minimum gap, the
 * case deep enough for the parts that reach into it, and the face plate thin enough for the wheel's
 * studs. Coordinates are millimetres, origin at the face centre, x to the right, y up.
 */
class PanelLayout {
  /** Outer size of the face plate and its thickness. */
  public final width:Float;
  public final height:Float;
  public final thickness:Float;
  /** Case wall thickness; the usable face is inside it. */
  public final wall:Float;
  /** Free depth inside the case behind the face plate. */
  public final caseInnerDepth:Float;
  public final controls:Array<PlacedPart>;
  /** Space kept clear between a part and the usable face edge. */
  public final edgeMargin:Float;
  /** Smallest gap between the footprints of two parts. */
  public final minGap:Float;

  public function new(dimensions:PanelDimensions,
      controls:Array<PlacedPart>,
      ?options:PanelLayoutOptions) {
    final edgeMargin = options?.edgeMargin ?? 2.0;
    final minGap = options?.minGap ?? 5.0;
    for (v in [
      dimensions.width,
      dimensions.height,
      dimensions.thickness,
      dimensions.wall,
      dimensions.caseInnerDepth,
      edgeMargin,
      minGap
    ]) {
      if (!(v > 0) || !Math.isFinite(v)) throw "Pendant face dimensions must be positive";
    }
    if (dimensions.wall * 2 >= dimensions.width
      || dimensions.wall * 2 >= dimensions.height) {
      throw "Wall is thicker than the face";
    }
    final ids:Array<String> = [];
    for (c in controls) {
      if (ids.contains(c.id)) throw 'Duplicate control ${c.id}';
      ids.push(c.id);
    }
    this.width = dimensions.width;
    this.height = dimensions.height;
    this.thickness = dimensions.thickness;
    this.wall = dimensions.wall;
    this.caseInnerDepth = dimensions.caseInnerDepth;
    this.controls = controls.copy();
    this.edgeMargin = edgeMargin;
    this.minGap = minGap;
  }

  public function control(id:String):PlacedPart {
    for (c in controls) {
      if (c.id == id) return c;
    }
    throw 'Unknown control $id';
  }

  /** A copy with one control moved, for layout search. */
  public function withControl(moved:PlacedPart):PanelLayout return PanelLayout({
    width: width,
    height: height,
    thickness: thickness,
    wall: wall,
    caseInnerDepth: caseInnerDepth
  }, [for (c in controls) c.id == moved.id ? moved : c], {
    edgeMargin: edgeMargin,
    minGap: minGap
  });

  public function usableHalfWidth():Float return width / 2 - wall - edgeMargin;
  public function usableHalfHeight():Float return height / 2 - wall - edgeMargin;

  /** The deepest any part reaches behind the face plate. */
  public function requiredInnerDepth():Float {
    var depth = 0.0;
    for (c in controls) depth = Math.max(depth, c.behind());
    return depth;
  }

  /** Height of the case above the table with the face up, including whatever stands highest on the face. */
  public function overallHeight():Float {
    var above = 0.0;
    for (c in controls) above = Math.max(above, c.above());
    return caseInnerDepth + thickness + above;
  }

  public function partsMassGrams():Float {
    var mass = 0.0;
    for (c in controls) mass += c.massGrams();
    return mass;
  }

  /** The controls whose numbers are still placeholders. */
  public function assumed():Array<String> return [for (c in controls) if (c.source() == "assumed") c.id];

  public function problems():Array<String> {
    final found:Array<String> = [];
    final hw = usableHalfWidth();
    final hh = usableHalfHeight();
    for (c in controls) {
      final box = FootprintGeometry.extent(c.keepOut(), c.x, c.y);
      if (box.x0 < -hw - 1e-9 || box.x1 > hw + 1e-9 || box.y0 < -hh - 1e-9 || box.y1 > hh + 1e-9)
        found.push('${c.id} does not fit inside the usable face (needs x within ${fmt(hw)}, y within ${fmt(hh)} with its keep-out)');
      for (hole in c.holes()) {
        final r = hole.diameter / 2;
        if (Math.abs(c.x + hole.x) + r > width / 2 - wall
          || Math.abs(c.y + hole.y) + r > height / 2 - wall) {
          found.push('a hole of ${c.id} reaches the case wall');
        }
      }
    }
    for (c in controls) {
      final box = FootprintGeometry.extent(c.body(), c.x, c.y);
      final wx = width / 2 - wall + 1e-9;
      final wy = height / 2 - wall + 1e-9;
      if (box.x0 < -wx
        || box.x1 > wx || box.y0 < -wy || box.y1 > wy) {
        found.push('the body of ${c.id} reaches into the case wall');
      }
    }
    for (i in 0...controls.length) {
      for (j in i + 1...controls.length) {
        final gap = gapBetween(controls[i], controls[j]);
        if (gap < minGap - 1e-9)
          found.push('${controls[i].id} and ${controls[j].id} are ${fmt(gap)} mm apart, less than ${fmt(minGap)}');
      }
    }
    for (i in 0...controls.length) {
      for (j in i + 1...controls.length) {
        final overlap = bodyGapBetween(controls[i], controls[j]);
        if (overlap < -1e-9)
          found.push('the bodies of ${controls[i].id} and ${controls[j].id} overlap behind the face by ${fmt(-overlap)} mm');
      }
    }
    if (requiredInnerDepth() > caseInnerDepth + 1e-9) {
      var deepest = controls[0];
      for (c in controls) {
        if (c.behind() > deepest.behind()) deepest = c;
      }
      found.push('${deepest.id} reaches ${fmt(deepest.behind())} mm behind the face but the case has ${fmt(caseInnerDepth)}');
    }
    for (c in controls) {
      if (thickness > c.maxPanelThickness()
        + 1e-9) {
        found.push('the panel is ${fmt(thickness)} mm thick but ${c.id} allows ${fmt(c.maxPanelThickness())}');
      }
    }
    return found;
  }

  /** Gap between the keep-outs of two parts (negative when they overlap). */
  public static function gapBetween(a:PlacedPart, b:PlacedPart):Float return FootprintGeometry.gap(a.keepOut(),
    a.x,
    a.y,
    b.keepOut(),
    b.x,
    b.y);

  /** Gap between the rear bodies of two parts (negative when they overlap). */
  public static function bodyGapBetween(a:PlacedPart, b:PlacedPart):Float return FootprintGeometry.gap(a.body(),
    a.x,
    a.y,
    b.body(),
    b.x,
    b.y);

  static function fmt(v:Float):String return '${v.roundTo(1)}';
}

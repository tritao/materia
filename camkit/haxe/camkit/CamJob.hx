package camkit;

import cadkit.Face;
import spatialkit.Degrees;
import spatialkit.Metres;
import spatialkit.Millimetres;
import spatialkit.Radians;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryOffset;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.ArcFitting;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.path.SpindleDirection;
import toolpathkit.path.ToolpathOp;
import toolpathkit.path.ToolpathProgram;
import toolpathkit.setup.Setup;
import toolpathkit.tool.Tool;
import toolpathkit.tool.ToolLibrary;

/** 2.5D toolpath producer. All inputs here are metres and metres/second. */
class CamJob {
  public final safeZ:Float;
  public final spindleRpm:Float;

  /**
		How far a cutting move may round the corner into the next one (G64 P),
		in metres; zero stops exactly at every corner. Plunges and ramps always
		stop exactly.
	**/
  public final blendTolerance:Float;

  /**
		How far an arc may stray from the cutting lines it replaces, in metres:
		a circle that the contours polygonized is cut as G2/G3 again (see
		`ArcFitting`). Zero keeps every line.
	**/
  public final arcTolerance:Float;

  var current:Vec3;
  var selectedTool:Int = -1;
  var requestedSpindleRpm:Float;
  var selectedSpindleRpm:Float = -1;

  /** The G43 length in effect; moves are programmed at the tool tip. */
  var activeLength:Float = 0.0;

  var operationNumber:Int = 0;
  final spindleSpinUpSeconds:Float;
  final initialRetract:Bool;
  final cutDirection:Null<CamCutDirection>;
  final approachClearance:Float;
  var ops:Array<ToolpathOp> = [];
  final indexed:Map<String, Float> = new Map();
  var tools:Array<Tool> = [];
  var endPosition:Null<Vec3> = null;

  /**
		`safeZ` is the lowest height for rapid traverses over the work. `initial`
		is where the spindle starts, before any tool length applies; it must be
		clear of the work, since the first tool is loaded there.
	**/
  public function new(safeZ:Float,
      spindleRpm:Float,
      ?initial:Vec3,
      blendTolerance:Float = 0.0,
      arcTolerance:Float = 0.0,
      spindleSpinUpSeconds:Float = 0.0,
      initialRetract:Bool = false,
      ?cutDirection:CamCutDirection,
      approachClearance:Float = 0.001) {
    if (!Math.isFinite(safeZ)
      || !Math.isFinite(spindleRpm) || spindleRpm <= 0.0) throw "CAM needs finite safe Z and positive spindle RPM";
    if (!Math.isFinite(blendTolerance)
      || blendTolerance < 0.0) throw "CAM blend tolerance must be finite and not negative";
    this.blendTolerance = blendTolerance;
    if (!Math.isFinite(arcTolerance) || arcTolerance < 0.0) throw "CAM arc tolerance must be finite and not negative";
    if (!Math.isFinite(spindleSpinUpSeconds) || spindleSpinUpSeconds < 0) throw "Invalid spindle spin-up dwell";
    this.spindleSpinUpSeconds = spindleSpinUpSeconds;
    this.initialRetract = initialRetract;
    this.cutDirection = cutDirection;
    if (!Math.isFinite(approachClearance) || approachClearance <= 0) throw "Invalid CAM approach clearance";
    this.approachClearance = approachClearance;
    this.arcTolerance = arcTolerance;
    this.safeZ = safeZ;
    this.spindleRpm = spindleRpm;
    this.requestedSpindleRpm = spindleRpm;
    current = initial == null ? new Vec3(0.0, 0.0, 0.0) : initial;
  }

  /** Explicit boundary conversion from millimetre CAD/machining parameters into CAM metres. */
  public static inline function mm(value:Float):Metres return Millimetres.of(value).toMetres();

  /** Explicit boundary conversion from `Millimetres` into CAM metres. */
  public static inline function fromMillimetres(value:Millimetres):Metres return value.toMetres();

  /** Explicit boundary conversion from CAM metres to `Millimetres`. */
  public static inline function toMillimetres(value:Metres):Millimetres return value.toMillimetres();

  /** Explicit boundary conversion from degree angular parameters into CAM radians. */
  public static inline function deg(value:Float):Radians return Degrees.of(value).toRadians();

  /** Modal operation RPM; the next operation emits a speed change even when the tool stays loaded. */
  public function withSpindleSpeed(rpm:Float):CamJob {
    if (!Math.isFinite(rpm) || rpm <= 0) throw "CAM operation RPM must be positive";
    requestedSpindleRpm = rpm;
    return this;
  }

  /** Sheet profile with explicit tabs, optional onion/skin pass, tangent leads and profile ramps. */
  public function sheetProfile(contour:CamContour,
      tool:Tool,
      bottom:Float,
      feed:Float,
      settings:camkit.CamSheetProfile.CamSheetProfileSettings):CamJob {
    require(contour, tool, bottom, feed);
    if (settings == null) throw "Sheet profile settings are required";
    var plan = CamSheetProfile.plan(contour, tool, settings);
    var skin:Float = settings.onionSkin == null ? 0.0 : settings.onionSkin;
    if (!Math.isFinite(skin) || skin < 0 || bottom + skin >= contour.z) throw "Invalid onion-skin thickness";
    for (tab in plan.tabs) if (bottom + tab.thickness >= contour.z) throw "Tabs must be thinner than the sheet";
    var step:Float = settings.stepDown == null ? 0.002 : settings.stepDown;
    var levels = depthLevels(contour.z, bottom + skin, step);
    if (skin > 0 && settings.skinPass == true) levels.push(bottom);
    var entryFeed = checkedEntryFeed(feed, settings.plungeFeed);
    var direction = settings.direction == null ? CamCutDirection.Climb : settings.direction;
    if (settings.spindleRpm != null) withSpindleSpeed(settings.spindleRpm);
    var span = nextSpan(settings.featureRef);
    selectTool(tool, span);
    for (i in 0...levels.length) {
      var level = levels[i], prior = i == 0 ? contour.z : levels[i - 1];
      var pass = CamSheetProfile.pass(plan, level, prior, bottom, plan.rampLength > 0);
      var start = GeometryTools.pointAt(pass[0], 0);
      var leadIn = plan.leadRadius > 0 ? CamSheetProfile.lead(plan, start.z, direction, false) : null;
      var entry = leadIn == null ? start : GeometryTools.pointAt(leadIn, 0);
      rapidToSafeXY(entry.x, entry.y, span);
      approachFlush(entry.x, entry.y, prior, contour.z, entryFeed, span);
      feedTo(entry, entryFeed, span);
      if (leadIn != null) feedGeometry(leadIn, feed, span);
      for (g in pass) sheetGeometry(g, feed, entryFeed, span);
      // A ramp descends over its first run; finish the entire perimeter at this level.
      if (plan.rampLength > 0) for (g in CamSheetProfile.pass(plan, level, level, bottom, false)) sheetGeometry(g,
        feed,
        entryFeed,
        span);
      if (plan.leadRadius > 0) feedGeometry(CamSheetProfile.lead(plan, level, direction, true), feed, span);
      rapid(new Vec3(current.x, current.y, safeZ), span);
    }
    return this;
  }

  function sheetGeometry(g:PathGeometry, feed:Float, plungeFeed:Float, span:Provenance):Void {
    var a = GeometryTools.pointAt(g, 0), b = GeometryTools.pointAt(g, GeometryTools.length(g));
    var vertical = switch (g) {
      case Line(_, _):
        Math.abs(a.x - b.x) < 1e-12 && Math.abs(a.y - b.y) < 1e-12;
      case _:
        false;
    };
    var kind = b.z < a.z - 1e-12 ? (vertical ? MoveKind.Plunge : MoveKind.Ramp) : MoveKind.Cut;
    ops.push(ToolpathOp.Move(kind,
      g,
      vertical ? plungeFeed : feed,
      Math.abs(a.z - b.z) > 1e-12 ? 0 : blendTolerance,
      span));
    current = b;
  }

  /** Bidirectional raster surfacing of the declared rectangle; cutter centres reach every edge. */
  public function surface(low:Vec3,
      high:Vec3,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      stepDown:Float = 0.002,
      ?plungeFeed:Float,
      ?featureRef:String):CamJob {
    if (low == null || high == null || high.x <= low.x
      || high.y <= low.y || Math.abs(low.z - high.z) > 1e-10 || !Math.isFinite(depth) || depth >= low.z
      || !Math.isFinite(feed) || feed <= 0 || !Math.isFinite(stepOver) || stepOver <= 0 || tool == null
      || stepOver > tool.diameter || safeZ <= low.z) throw "Invalid surfacing rectangle or cutting parameters";
    for (p in [low, high]) if (!Math.isFinite(p.x)
      || !Math.isFinite(p.y) || !Math.isFinite(p.z)) throw "Surfacing bounds must be finite";
    checkReach(tool, low.z - depth);
    var entryFeed = checkedEntryFeed(feed, plungeFeed), span = nextSpan(featureRef);
    var levels = depthLevels(low.z, depth, stepDown), rows = Std.int(Math.ceil((high.y - low.y) / stepOver));
    if (rows > 100000) throw "Surfacing row limit exceeded";
    selectTool(tool, span);
    for (i in 0...levels.length) {
      var level = levels[i],
        prior = i == 0 ? low.z : levels[i - 1],
        left = low.x - tool.diameter / 2,
        right = high.x + tool.diameter / 2;
      rapidToSafeXY(left, low.y, span);
      rapid(new Vec3(left, low.y, Math.min(safeZ, prior + approachClearance)), span);
      feedTo(new Vec3(left, low.y, level), entryFeed, span);
      for (row in 0...rows + 1) {
        var y = low.y + (high.y - low.y) * row / rows, x = row % 2 == 0 ? right : left;
        feedTo(new Vec3(current.x, y, level), feed, span);
        feedTo(new Vec3(x, y, level), feed, span);
      }
      rapid(new Vec3(current.x, current.y, safeZ), span);
    }
    return this;
  }

  /** Offset closed profile; `outside` and `inside` use the cutter radius. */
  public function profile(contour:CamContour,
      tool:Tool,
      depth:Float,
      feed:Float,
      ?side:String = "outside",
      ?stepDown:Float = 0.002,
      ?plungeFeed:Null<Float>,
      ?featureRef:String,
      ?startDepth:Float,
      ?contactHeight:Float):CamJob {
    require(contour, tool, depth, feed);
    var radius = tool.diameter * 0.5;
    if (contactHeight != null) {
      if (!Math.isFinite(contactHeight) || contactHeight < 0
        || contactHeight > tool.profile().fluteLength()) throw "Profile contact height must lie on the declared cutter";
      if (contactHeight > 0) radius = tool.profile().below(contactHeight).topRadius();
      else {
        // A drafted edge references the exact flat tip of its declared
        // tapered cutter, rather than the maximum flute diameter.
        radius = switch tool.profile().segments[0] {
          case Line(_, z0, r, z1, zone) if (z0 == 0 && z1 == 0 && zone == Cutting):
            r;
          default:
            throw "Zero-height profile contact needs a flat cutting tip";
        };
      }
    }
    var entryFeed = checkedEntryFeed(feed, plungeFeed);
    if (side != "outside" && side != "inside" && side != "on") throw 'Unknown CAM profile side "$side"';
    var levels = depthLevels(startDepth == null ? contour.z : startDepth, depth, stepDown);
    if (side != "on") offsetPath(contour, radius, levels[0], side == "outside");
    var reliefs = side == "on" ? new Array<Vec3>() : CamExactBoundary.reliefCenters(contour,
      radius,
      side == "outside");
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    for (index in 0...levels.length) {
      var level = levels[index];
      var prior = index == 0 ? (startDepth == null ? contour.z : startDepth) : levels[index - 1];
      cutReliefs(reliefs, level, entryFeed, span);
      var top = startDepth == null ? contour.z : startDepth;
      if (side == "on") cutLoop(contour, level, feed, entryFeed, span, prior, top);
      else cutOffset(contour, radius, level, feed, entryFeed, span, side == "outside", prior, top);
    }
    return this;
  }

  /** Profile a planar CAD face, completing each hole before releasing its outer edge. */
  public function profileFace(face:Face,
      tool:Tool,
      depth:Float,
      feed:Float,
      ?stepDown:Float = 0.002,
      ?unit:String = "mm",
      ?chordToleranceMetres:Float = 0.00005,
      ?plungeFeed:Null<Float>):CamJob {
    var boundaries = CamContour.fromFaceBoundaries(face, unit, chordToleranceMetres);
    var outer = boundaries[0];
    require(outer, tool, depth, feed);
    checkedEntryFeed(feed, plungeFeed);
    depthLevels(outer.z, depth, stepDown);
    offsetPath(outer, tool.diameter * 0.5, depth, true);
    for (i in 1...boundaries.length) {
      require(boundaries[i], tool, depth, feed);
      depthLevels(boundaries[i].z, depth, stepDown);
      offsetPath(boundaries[i], tool.diameter * 0.5, depth, false);
    }
    for (i in 1...boundaries.length) profile(boundaries[i],
      tool,
      depth,
      feed,
      "inside",
      stepDown,
      plungeFeed,
      faceRef(face));
    profile(outer, tool, depth, feed, "outside", stepDown, plungeFeed, faceRef(face));
    return this;
  }

  /** Clear a pocket with a separate plunge feed and ramps where spans allow. */
  public function pocket(contour:CamContour,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      ?stepDown:Float = 0.002,
      ?plungeFeed:Null<Float>,
      ?featureRef:String):CamJob {
    require(contour, tool, depth, feed);
    if (!Math.isFinite(stepOver) || stepOver <= 0.0
      || stepOver > tool.diameter) throw "CAM pocket step-over must be positive and no larger than tool diameter";
    var entryFeed = checkedEntryFeed(feed, plungeFeed);
    var levels = depthLevels(contour.z, depth, stepDown);
    var reliefs = CamExactBoundary.reliefCenters(contour, tool.diameter * 0.5, false);
    if (contour.exactBoundary != null && offsetPath(contour, tool.diameter * 0.5, levels[0], false).length == 0) {
      var span = nextSpan(featureRef);
      selectTool(tool, span);
      for (level in levels) cutReliefs(reliefs, level, entryFeed, span);
      return this;
    }
    if (hasConcaveCorner(contour)) {
      var radius = tool.diameter * 0.5;
      var passes = CamPocketPlanner.plan(contour, radius, stepOver);
      offsetPath(contour, radius, levels[0], false);
      var span = nextSpan(featureRef);
      selectTool(tool, span);
      for (index in 0...levels.length) {
        var level = levels[index];
        cutReliefs(reliefs, level, entryFeed, span);
        var prior = index == 0 ? contour.z : levels[index - 1];
        cutPocketPasses(passes, level, prior, contour.z, feed, entryFeed, span, contour, [], radius);
        cutPocketBoundary(contour, radius, level, prior, feed, entryFeed, span, false);
      }
      return this;
    }
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    var inset = tool.diameter * 0.5;
    var rounds = 0;
    var rings:Array<CamContour> = [];
    while (rounds < 10000) {
      var path:CamContour;
      try path = contour.inset(inset) catch (error:Dynamic) {
        var message = Std.string(error);
        if (message.indexOf("exhausted") >= 0 || message.indexOf("zero area") >= 0
          || message.indexOf("distinct vertices") >= 0 || message.indexOf("self-intersects") >= 0) break;
        throw error;
      }
      rings.push(path);
      inset += stepOver;
      rounds++;
    }
    if (rounds == 0) throw "Tool does not fit inside CAM pocket";
    if (rounds >= 10000) throw "CAM pocket exceeds 10000 clearing rings";
    for (index in 0...levels.length) {
      var level = levels[index];
      cutReliefs(reliefs, level, entryFeed, span);
      var prior = index == 0 ? contour.z : levels[index - 1];
      for (ring in 0...rings.length) cutPocketRing(rings[ring], level, prior, contour.z, feed, entryFeed, span,
        ring == 0);
    }
    return this;
  }

  /** Clear a face around its internal islands, then finish every boundary. */
  public function pocketFace(face:Face,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      ?stepDown:Float = 0.002,
      ?unit:String = "mm",
      ?chordToleranceMetres:Float = 0.00005,
      ?plungeFeed:Null<Float>):CamJob {
    var boundaries = CamContour.fromFaceBoundaries(face, unit, chordToleranceMetres);
    return pocketContours(boundaries[0],
      boundaries.slice(1),
      tool,
      depth,
      feed,
      stepOver,
      stepDown,
      plungeFeed,
      faceRef(face));
  }

  /** Clear explicit contour space while keeping its islands. All coordinates
	 * are metres in one XY work plane; setup/stock validation remains with Setup.
	 */
  public function pocketContours(outer:CamContour,
      islands:Null<Array<CamContour>>,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      stepDown:Float = 0.002,
      ?plungeFeed:Null<Float>,
      ?featureRef:String):CamJob {
    if (islands == null) throw "CAM pocket needs an island contour list";
    if (islands.length == 0) return pocket(outer, tool, depth, feed, stepOver, stepDown, plungeFeed, featureRef);
    require(outer, tool, depth, feed);
    if (!Math.isFinite(stepOver) || stepOver <= 0.0
      || stepOver > tool.diameter) throw "CAM pocket step-over must be positive and no larger than tool diameter";
    var entryFeed = checkedEntryFeed(feed, plungeFeed);
    var radius = tool.diameter * 0.5;
    var levels = depthLevels(outer.z, depth, stepDown);
    for (island in islands) {
      require(island, tool, depth, feed);
      if (Math.abs(island.z - outer.z) > 1e-8) throw "CAM pocket boundaries must share a work plane";
    }
    var passes = CamPocketPlanner.plan(outer, radius, stepOver, islands);
    var outerPath = offsetPath(outer, radius, levels[0], false);
    for (island in islands) {
      GeometryOffset.validateProfile(island.vertices, outerPath, radius, false);
      var islandPath = offsetPath(island, radius, levels[0], true);
      GeometryOffset.validateProfile(outer.vertices, islandPath, radius, true);
      for (other in islands) if (other != island) GeometryOffset.validateProfile(other.vertices,
        islandPath,
        radius,
        false);
    }
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    for (index in 0...levels.length) {
      var level = levels[index];
      var prior = index == 0 ? outer.z : levels[index - 1];
      cutPocketPasses(passes, level, prior, outer.z, feed, entryFeed, span, outer, islands, radius);
      for (island in islands) cutPocketBoundary(island, radius, level, prior, feed, entryFeed, span, true);
      cutPocketBoundary(outer, radius, level, prior, feed, entryFeed, span, false);
    }
    return this;
  }

  function cutPocketPasses(passes:Array<{y:Float, left:Float, right:Float}>,
      level:Float,
      prior:Float,
      surface:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      contour:CamContour,
      islands:Array<CamContour>,
      radius:Float):Void {
    var first = true;
    for (pass in passes) {
      var forward = cutDirection != CamCutDirection.Conventional;
      var start = new Vec3(forward ? pass.left : pass.right, pass.y, level);
      var end = new Vec3(forward ? pass.right : pass.left, pass.y, level);
      var local = !first && CamPocketPlanner.canLink(contour, islands, radius, current, start);
      if (local) {
        var z = Math.min(safeZ, prior + approachClearance);
        rapid(new Vec3(current.x, current.y, z), span);
        feedTo(new Vec3(start.x, start.y, z), feed, span);
      }
      enterPocket(start, end, prior, surface, feed, plungeFeed, span, local, true);
      feedTo(end, feed, span);
      first = false;
    }
    rapid(new Vec3(current.x, current.y, safeZ), span);
  }

  function cutPocketRing(contour:CamContour,
      level:Float,
      prior:Float,
      surface:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      flush:Bool):Void {
    if (cutDirection != null && ((contour.signedArea > 0) != (cutDirection == CamCutDirection.Climb))) {
      var reversed = contour.vertices.copy();
      reversed.reverse();
      contour = new CamContour(reversed);
    }
    var first = contour.vertices[0], next = contour.vertices[1];
    var start = new Vec3(first.x, first.y, level);
    enterPocket(start, new Vec3(next.x, next.y, level), prior, surface, feed, plungeFeed, span, false, flush);
    for (i in 1...contour.vertices.length) {
      var point = contour.vertices[i];
      feedTo(new Vec3(point.x, point.y, level), feed, span);
    }
    feedTo(start, feed, span);
    rapid(new Vec3(start.x, start.y, safeZ), span);
  }

  /**
   * Descends at (x, y) to `approachClearance` above `prior`, the floor the previous level left. A cutter on its own
   * offset path stands flush against the wall the earlier levels cut from `surface` down to `prior`, and a rapid
   * there grazes it with any drive displacement, so it rapids only to the clearance above `surface` and plunges the rest
   * at `entryFeed`.
   */
  function approachFlush(x:Float, y:Float, prior:Float, surface:Float, entryFeed:Float, span:Provenance):Void {
    var top = Math.min(safeZ, Math.max(prior, surface) + approachClearance),
      low = Math.min(safeZ, prior + approachClearance);
    rapid(new Vec3(x, y, top), span);
    if (low < top - 1e-12) feedTo(new Vec3(x, y, low), entryFeed, span);
  }

  function cutPocketBoundary(contour:CamContour,
      radius:Float,
      level:Float,
      prior:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      outside:Bool):Void {
    var path = offsetPath(contour, radius, level, outside);
    var start = GeometryTools.pointAt(path[0], 0.0);
    // A chord across an arc can enter the retained island. Only a straight
    // boundary supports the existing linear entry ramp; arcs enter vertically.
    var next = switch path[0] {
      case Line(_, end):
        end;
      case _:
        start;
    };
    enterPocket(start, next, prior, contour.z, feed, plungeFeed, span, false, true);
    for (geometry in path) feedGeometry(geometry, feed, span);
    rapid(new Vec3(start.x, start.y, safeZ), span);
  }

  /** Approach above stock, then ramp and retrace or plunge at its own feed. `flush` entries start on the pass that
   * runs along the pocket's wall; see `approachFlush`. */
  function enterPocket(start:Vec3,
      firstEnd:Vec3,
      prior:Float,
      surface:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      localLink:Bool = false,
      flush:Bool = false):Void {
    if (!localLink) rapidToSafeXY(start.x, start.y, span);
    if (flush) approachFlush(start.x, start.y, prior, surface, plungeFeed, span);
    else rapid(new Vec3(start.x, start.y, Math.min(safeZ, prior + approachClearance)), span);
    feedTo(new Vec3(start.x, start.y, prior), plungeFeed, span);
    var drop = prior - start.z;
    var slope = Math.min(0.1, plungeFeed / feed);
    var run = drop / slope;
    var dx = firstEnd.x - start.x, dy = firstEnd.y - start.y;
    var length = Math.sqrt(dx * dx + dy * dy);
    if (cutDirection == null && drop > 1e-10 && run <= length + 1e-12) {
      var fraction = Math.min(1.0, run / length);
      var rampEnd = new Vec3(start.x + dx * fraction, start.y + dy * fraction, start.z);
      feedTo(rampEnd, feed, span);
      // The ramp leaves a shallow wedge. Recut it at the requested depth.
      feedTo(start, feed, span);
    } else feedTo(start, plungeFeed, span);
  }

  static function checkedEntryFeed(feed:Float, requested:Null<Float>):Float {
    var value:Float = requested == null ? feed * 0.25 : requested;
    if (!Math.isFinite(value)
      || value <= 0.0 || value > feed) throw "CAM plunge feed must be positive and no greater than cutting feed";
    return value;
  }

  static function hasConcaveCorner(contour:CamContour):Bool {
    var vertices = contour.vertices;
    var orientation = contour.signedArea > 0.0 ? 1.0 : -1.0;
    for (i in 0...vertices.length) {
      var a = vertices[i], b = vertices[(i + 1) % vertices.length];
      var c = vertices[(i + 2) % vertices.length];
      var abx = b.x - a.x, aby = b.y - a.y;
      var bcx = c.x - b.x, bcy = c.y - b.y;
      var turn = orientation
        * (abx * bcy - aby * bcx) / (Math.sqrt(abx * abx + aby * aby) * Math.sqrt(bcx * bcx + bcy * bcy));
      if (turn < -1e-9) return true;
    }
    return false;
  }

  /** Expand hole centres into safe rapid, feed, and retract moves. */
  public function drill(holes:Array<Vec3>,
      tool:Tool,
      depth:Float,
      retractZ:Float,
      feed:Float,
      ?featureRef:String,
      peckDepth:Float = 0):CamJob {
    checkHoles(holes, tool, depth, retractZ, feed);
    if (!Math.isFinite(peckDepth) || peckDepth < 0) throw "Invalid drill peck depth";
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(new Vec3(hole.x, hole.y, retractZ), span);
      var prior = hole.z;
      var increment = peckDepth == 0 ? hole.z - depth : peckDepth;
      if ((hole.z - depth) / increment > 10000) throw "Drill exceeds peck count limit";
      while (prior > depth + 1e-12) {
        var next = Math.max(depth, prior - increment);
        rapid(new Vec3(hole.x, hole.y, Math.min(retractZ, prior + approachClearance)), span);
        feedTo(new Vec3(hole.x, hole.y, next), feed, span);
        rapid(new Vec3(hole.x, hole.y, retractZ), span);
        prior = next;
      }
      rapid(new Vec3(hole.x, hole.y, safeZ), span);
    }
    return this;
  }

  /**
    Turns rotary `joint` to `position` (radians) with the tool at or above safe Z. A 3+1 job's work origin lies on the
    rotary axis, so its coordinates stay and the part turns under them; `safeZ` has to clear everything that turns.
  **/
  public function index(joint:String, position:Float, ?featureRef:String):CamJob {
    if (joint == null || joint.length == 0
      || !Math.isFinite(position)) throw "CAM index needs a rotary joint and a finite position";
    if (indexed.get(joint) == position) return this;
    var span = nextSpan(featureRef);
    if (current.z < safeZ) rapid(new Vec3(current.x, current.y, safeZ), span);
    ops.push(ToolpathOp.PositionJoint(joint, position, span));
    indexed.set(joint, position);
    return this;
  }

  /** Typed rotary indexing accepting `Radians` so degree/radian inputs cannot be mixed silently. */
  public function indexAngle(joint:String, angle:Radians, ?featureRef:String):CamJob return index(joint,
    angle.value,
    featureRef);

  /**
    Taps each hole to `depth`: feeds in at `pitch` per spindle revolution, reverses the spindle, feeds out the same
    way and runs forward again.
  **/
  public function tap(holes:Array<Vec3>,
      tool:Tool,
      depth:Float,
      retractZ:Float,
      pitch:Float,
      rpm:Float,
      ?featureRef:String):CamJob {
    if (!Math.isFinite(pitch) || pitch <= 0
      || !Math.isFinite(rpm) || rpm <= 0) throw "CAM tapping needs a positive pitch and speed";
    var feed = pitch * rpm / 60;
    checkHoles(holes, tool, depth, retractZ, feed);
    withSpindleSpeed(rpm);
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(new Vec3(hole.x, hole.y, retractZ), span);
      feedTo(new Vec3(hole.x, hole.y, depth), feed, span);
      ops.push(ToolpathOp.Spindle(CounterClockwise, rpm, span));
      feedTo(new Vec3(hole.x, hole.y, retractZ), feed, span);
      ops.push(ToolpathOp.Spindle(Clockwise, rpm, span));
      rapid(new Vec3(hole.x, hole.y, safeZ), span);
    }
    return this;
  }

  /** Bores each hole to `depth` and feeds back out, so the cutter never rapids along the finished wall. */
  public function bore(holes:Array<Vec3>,
      tool:Tool,
      depth:Float,
      retractZ:Float,
      feed:Float,
      ?featureRef:String):CamJob {
    checkHoles(holes, tool, depth, retractZ, feed);
    var span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(new Vec3(hole.x, hole.y, retractZ), span);
      feedTo(new Vec3(hole.x, hole.y, depth), feed, span);
      feedTo(new Vec3(hole.x, hole.y, retractZ), feed, span);
      rapid(new Vec3(hole.x, hole.y, safeZ), span);
    }
    return this;
  }

  function checkHoles(holes:Array<Vec3>, tool:Tool, depth:Float, retractZ:Float, feed:Float):Void {
    if (holes == null || holes.length == 0 || tool == null || !Math.isFinite(depth) || !Math.isFinite(retractZ)
      || !Math.isFinite(feed) || feed <= 0.0) throw "CAM hole cycle needs holes, tool, depth, retract and feed";
    for (hole in holes) {
      if (hole == null || !Math.isFinite(hole.x) || !Math.isFinite(hole.y) || !Math.isFinite(hole.z) || depth >= hole.z
        || retractZ < hole.z || safeZ < retractZ) throw "CAM hole depth and retract must lie below safe Z";
      checkReach(tool, hole.z - depth);
    }
  }

  /**
    Cuts waterline levels (`CamWaterline`) in order. A linked loop is reached by feeding across its level from where the
    last one ended; any other is entered from safe Z, plunging at `plungeFeed` from just above the level cut before (from
    safe Z when guarded), at its lead-in point when it has one.
  **/
  public function waterline(levels:Array<CamWaterline.CamLevel>,
      tool:Tool,
      feed:Float,
      ?plungeFeed:Float,
      ?featureRef:String):CamJob {
    if (levels == null || tool == null || !Math.isFinite(feed)
      || feed <= 0.0) throw "CAM waterline needs levels, a tool and a feed";
    var entryFeed = checkedEntryFeed(feed, plungeFeed), span = nextSpan(featureRef), started = false;
    for (level in levels) for (loop in level.loops) {
      var start = GeometryTools.pointAt(loop.path[0], 0.0);
      if (Math.abs(start.z - level.z) > 1e-9 || level.prior >= safeZ
        || level.z >= level.prior) throw "CAM waterline loop lies off its level or above safe Z";
      if (!started) {
        selectTool(tool, span);
        started = true;
      }
      var entry = loop.entry;
      if (loop.linked && Math.abs(current.z - level.z) <= 1e-12) feedTo(start, feed, span);
      else {
        var down = entry == null ? start : entry;
        rapidToSafeXY(down.x, down.y, span);
        if (loop.guarded != true) rapid(new Vec3(down.x, down.y, Math.min(safeZ, level.prior + approachClearance)),
          span);
        feedTo(down, entryFeed, span);
        if (entry != null) feedTo(start, feed, span);
      }
      for (geometry in loop.path) feedGeometry(geometry, feed, span);
    }
    if (started) rapid(new Vec3(current.x, current.y, safeZ), span);
    return this;
  }

  /**
    Ball paths from `CamSurface.project`: each reached from safe Z, coming down rapid to its `above` plus the approach
    clearance over its start and feeding the rest.
  **/
  public function projection(paths:Array<CamSurface.CamSurfacePath>,
      tool:Tool,
      feed:Float,
      ?plungeFeed:Float,
      ?featureRef:String):CamJob {
    if (paths == null || tool == null || !Math.isFinite(feed)
      || feed <= 0.0) throw "CAM projection pass needs paths, a tool and a feed";
    var entryFeed = checkedEntryFeed(feed, plungeFeed), span = nextSpan(featureRef), started = false;
    for (path in paths) {
      var points = path.points;
      if (points.length < 2 || !Math.isFinite(path.above)
        || path.above < 0) throw "CAM projection path needs two points and its stock";
      var start = points[0];
      if (start.z + path.above >= safeZ) throw "CAM projection path lies above safe Z";
      if (!started) {
        selectTool(tool, span);
        started = true;
      }
      rapidToSafeXY(start.x, start.y, span);
      rapid(new Vec3(start.x, start.y, start.z + path.above + approachClearance), span);
      feedTo(start, entryFeed, span);
      for (k in 1...points.length) feedGeometry(PathGeometry.Line(points[k - 1], points[k]), feed, span);
    }
    if (started) rapid(new Vec3(current.x, current.y, safeZ), span);
    return this;
  }

  /**
    Ends the program with the spindle stopped at `machinePosition`, the
    controlled point in machine coordinates (G53): first straight up to its
    height, then across. A robot-tended machine parks there for loading.
  **/
  public function endAt(machinePosition:Vec3):CamJob {
    if (machinePosition == null || !Math.isFinite(machinePosition.x) || !Math.isFinite(machinePosition.y)
      || !Math.isFinite(machinePosition.z)) throw "CAM end position must be finite";
    endPosition = machinePosition;
    return this;
  }

  public function finish(?setup:Setup):ToolpathProgram {
    if (ops.length == 0) throw "CAM job has no operations";
    var result = ArcFitting.fit(ops, arcTolerance);
    var endSpan = Provenance.cam(operationNumber + 1);
    var placed = setup == null ? new Setup("1", new Vec3(0.0, 0.0, 0.0)) : setup;
    result.push(ToolpathOp.Spindle(Off, 0.0, endSpan));
    if (initialRetract || activeLength > 0) result.push(ToolpathOp.ToolLengthOffset(0, 0.0, endSpan));
    var end = endPosition;
    if (end != null) {
      var origin = placed.workOrigin;
      var here = new Vec3(current.x + origin.x, current.y + origin.y, current.z + origin.z + activeLength);
      if (end.z < here.z - 1e-12) throw "CAM end position is below the last retract";
      var raised = new Vec3(here.x, here.y, end.z);
      var parkSpan = Provenance.cam(operationNumber + 1, "end-position");
      result.push(ToolpathOp.MachineMove(MoveKind.Rapid, PathGeometry.Line(here, raised), 0.0, 0.0, parkSpan));
      result.push(ToolpathOp.MachineMove(MoveKind.Rapid, PathGeometry.Line(raised, end), 0.0, 0.0, parkSpan));
    }
    result.push(ToolpathOp.End(endSpan));
    var library = new ToolLibrary();
    for (tool in tools) library.set(tool);
    if (setup != null) result.unshift(ToolpathOp.SetSetup(placed.id, Provenance.cam(0)));
    return new ToolpathProgram(result, library, [placed]);
  }

  function cutLoop(contour:CamContour,
      depth:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      prior:Float,
      surface:Float):Void {
    if (cutDirection != null && ((contour.signedArea > 0) != (cutDirection == CamCutDirection.Climb))) {
      var vertices = contour.vertices.copy();
      vertices.reverse();
      contour = new CamContour(vertices);
    }
    var first = contour.vertices[0];
    rapidToSafeXY(first.x, first.y, span);
    approachFlush(first.x, first.y, prior, surface, plungeFeed, span);
    feedTo(new Vec3(first.x, first.y, depth), plungeFeed, span);
    for (i in 1...contour.vertices.length) {
      var next = contour.vertices[i];
      feedTo(new Vec3(next.x, next.y, depth), feed, span);
    }
    feedTo(new Vec3(first.x, first.y, depth), feed, span);
    rapid(new Vec3(first.x, first.y, safeZ), span);
  }

  function cutOffset(contour:CamContour,
      radius:Float,
      depth:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      outside:Bool,
      prior:Float,
      surface:Float):Void {
    var path = offsetPath(contour, radius, depth, outside);
    if (path.length == 0) return;
    var first = toolpathkit.geometry.GeometryTools.pointAt(path[0], 0.0);
    rapidToSafeXY(first.x, first.y, span);
    approachFlush(first.x, first.y, prior, surface, plungeFeed, span);
    feedTo(first, plungeFeed, span);
    for (geometry in path) feedGeometry(geometry, feed, span);
    rapid(new Vec3(first.x, first.y, safeZ), span);
  }

  function offsetPath(contour:CamContour, radius:Float, depth:Float, outside:Bool):Array<PathGeometry> {
    var path = contour.exactBoundary == null ? GeometryOffset.profile(contour.vertices,
      radius, depth, outside) : CamExactBoundary.offset(contour,
      radius,
      depth,
      outside);
    return orientPath(path, outside);
  }

  function orientPath(path:Array<PathGeometry>, outside:Bool):Array<PathGeometry> {
    if (cutDirection == null || path.length == 0) return path;
    var area = 0.0;
    for (g in path) {
      var previous = GeometryTools.pointAt(g, 0);
      for (i in 1...17) {
        var next = GeometryTools.pointAt(g, GeometryTools.length(g) * i / 16);
        area += previous.x * next.y - next.x * previous.y;
        previous = next;
      }
    }
    var ccw = (cutDirection == CamCutDirection.Climb) != outside;
    if ((area > 0) == ccw) return path;
    var result:Array<PathGeometry> = [];
    for (index in 0...path.length) switch path[path.length - index - 1] {
      case Line(a, b):
        result.push(Line(b, a));
      case Arc(center, radius, start, sweep):
        result.push(Arc(center, radius, start + sweep, -sweep));
      case _:
        throw "CAM ring direction needs planar line/arc geometry";
    }
    return result;
  }

  function cutReliefs(centers:Array<Vec3>, depth:Float, feed:Float, span:Provenance):Void {
    for (center in centers) {
      rapidToSafeXY(center.x, center.y, span);
      rapid(new Vec3(center.x, center.y, Math.min(safeZ, center.z + approachClearance)), span);
      feedTo(new Vec3(center.x, center.y, depth), feed, span);
      rapid(new Vec3(center.x, center.y, safeZ), span);
    }
  }

  function rapid(target:Vec3, span:Provenance):Void {
    if (current.distanceTo(target) > 1e-12) {
      var kind = target.z > current.z + 1e-12
        ? MoveKind.Retract : Math.abs(target.z - current.z) <= 1e-12 ? MoveKind.Link : MoveKind.Rapid;
      ops.push(ToolpathOp.Move(kind, PathGeometry.Line(current, target), 0.0, 0.0, span));
    }
    current = target;
  }

  function rapidToSafeXY(x:Float, y:Float, span:Provenance):Void {
    rapid(new Vec3(current.x, current.y, safeZ), span);
    rapid(new Vec3(x, y, safeZ), span);
  }

  function feedTo(target:Vec3, speed:Float, span:Provenance):Void {
    if (current.distanceTo(target) > 1e-12) {
      var kind = MoveKind.Cut;
      if (target.z < current.z - 1e-12) kind = Math.abs(target.x - current.x) <= 1e-12
        && Math.abs(target.y - current.y) <= 1e-12 ? MoveKind.Plunge : MoveKind.Ramp;
      ops.push(ToolpathOp.Move(kind,
        PathGeometry.Line(current, target),
        speed,
        kind == MoveKind.Cut ? blendTolerance : 0.0,
        span));
    }
    current = target;
  }

  function feedGeometry(geometry:PathGeometry, speed:Float, span:Provenance):Void {
    ops.push(ToolpathOp.Move(MoveKind.Cut, geometry, speed, blendTolerance, span));
    current = toolpathkit.geometry.GeometryTools.pointAt(geometry, toolpathkit.geometry.GeometryTools.length(geometry));
  }

  function selectTool(tool:Tool, span:Provenance):Void {
    var known = false;
    for (used in tools) if (used.number == tool.number) {
      if (used != tool) throw 'CAM job uses two different tools numbered ${tool.number}';
      known = true;
    }
    if (!known) tools.push(tool);
    if (selectedTool != tool.number) {
      // The first tool is loaded where the job starts, which must be clear: no
      // move is safe before the tool's length is known. Later changes retract
      // far enough that neither tool's tip comes below safe Z.
      if (selectedTool >= 0) {
        rapid(new Vec3(current.x, current.y, safeZ + Math.max(0.0, tool.length - activeLength)), span);
        ops.push(ToolpathOp.Spindle(Off, 0.0, span));
      }
      ops.push(ToolpathOp.ToolChange(tool.number, span));
      // A measured tool is programmed at its tip through G43; an unmeasured
      // one at the gauge line. The spindle has not moved, so its programmed
      // Z shifts by the change in offset.
      if (tool.length > 0.0 || activeLength > 0.0) {
        ops.push(ToolpathOp.ToolLengthOffset(tool.length > 0.0 ? tool.number : 0, tool.length, span));
        current = new Vec3(current.x, current.y, current.z + activeLength - tool.length);
        activeLength = tool.length;
      } else if (selectedTool < 0 && initialRetract) {
        ops.push(ToolpathOp.ToolLengthOffset(0, 0.0, span));
      }
      if (selectedTool < 0 && initialRetract) {
        var target = new Vec3(current.x, current.y, safeZ);
        ops.push(ToolpathOp.Move(MoveKind.Retract, PathGeometry.Line(current, target), 0.0, 0.0, span));
        current = target;
      }
      ops.push(ToolpathOp.Spindle(Clockwise, requestedSpindleRpm, span));
      if (spindleSpinUpSeconds > 0) ops.push(ToolpathOp.Dwell(spindleSpinUpSeconds, span));
      selectedTool = tool.number;
      selectedSpindleRpm = requestedSpindleRpm;
    } else if (selectedSpindleRpm != requestedSpindleRpm) {
      ops.push(ToolpathOp.Spindle(Clockwise, requestedSpindleRpm, span));
      if (spindleSpinUpSeconds > 0) ops.push(ToolpathOp.Dwell(spindleSpinUpSeconds, span));
      selectedSpindleRpm = requestedSpindleRpm;
    }
  }

  static function depthLevels(surface:Float, depth:Float, stepDown:Float):Array<Float> {
    if (!Math.isFinite(stepDown) || stepDown <= 0.0) throw "CAM step-down must be positive";
    var count = Std.int(Math.ceil((surface - depth) / stepDown));
    if (count < 1 || count > 10000) throw "CAM cut needs 1..10000 depth levels";
    return [for (level in 1...(count + 1)) Math.max(depth, surface - level * stepDown)];
  }

  static function faceRef(face:Face):Null<String> return face.index < 0 ? null : 'face:${face.index}';

  function nextSpan(?featureRef:String):Provenance return Provenance.cam(++operationNumber, featureRef);

  function checkReach(tool:Tool, depth:Float):Void {
    if (tool.fluteLength != null && depth > tool.fluteLength + 1e-10) throw "CAM depth exceeds flute length";
    if (tool.stickOut != null
      && depth + approachClearance > tool.stickOut + 1e-10) throw "CAM depth exceeds tool stick-out";
  }

  function require(contour:CamContour, tool:Tool, depth:Float, feed:Float):Void {
    if (contour == null
      || tool == null || tool.diameter <= 0.0 || !Math.isFinite(depth) || depth >= contour.z || !Math.isFinite(feed)
      || feed <= 0.0 || safeZ <= contour.z) throw "CAM cut needs a contour, cutter, depth, feed and safe Z";
    checkReach(tool, contour.z - depth);
  }
}

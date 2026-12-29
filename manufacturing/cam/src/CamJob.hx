package materia.cam;

import materia.cad.Face;
import materia.spatial.Degrees;
import materia.spatial.Metres;
import materia.spatial.Millimetres;
import materia.spatial.Radians;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ArcFitting;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

typedef CamJobOptions = {
  ?spindleSpinUpSeconds:Float,
  ?initialRetract:Bool,
  ?cutDirection:CamCutDirection,
  ?approachClearance:Float
}

typedef CamCutOptions = {
  ?stepDown:Float,
  ?plungeFeed:Float,
  ?featureRef:String
}

typedef CamProfileOptions = {
  ?plungeFeed:Float,
  ?featureRef:String,
  ?startDepth:Float,
  ?contactHeight:Float
}

typedef CamPocketOptions = {
  ?plungeFeed:Float,
  ?featureRef:String
}

typedef CamFaceOptions = {
  ?unit:String,
  ?chordToleranceMetres:Float,
  ?plungeFeed:Float
}

private typedef CamCutPass = {
  final level:Float;
  final prior:Float;
  final surface:Float;
  final feed:Float;
  final plungeFeed:Float;
  final span:Provenance;
}

/** 2.5D toolpath producer. All inputs here are metres and metres/second. */
class CamJob {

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
  final indexed:Map<String, Float> = Map();
  var tools:Array<Tool> = [];
  var endPosition:Null<Vec3> = null;

  /**
    `safeZ` is the lowest height for rapid traverses over the work. `initial`
    is where the spindle starts, before any tool length applies; it must be
    clear of the work, since the first tool is loaded there.
   **/
  public function new(public final safeZ:Float,
      public final spindleRpm:Float,
      ?initial:Vec3,
      blendTolerance:Float = 0.0,
      arcTolerance:Float = 0.0,
      ?options:CamJobOptions) {
    final spindleSpinUpSeconds = options?.spindleSpinUpSeconds ?? 0.0;
    final initialRetract = options?.initialRetract ?? false;
    final cutDirection = options?.cutDirection;
    final approachClearance = options?.approachClearance ?? 0.001;
    if (!Math.isFinite(safeZ)
      || !Math.isFinite(spindleRpm) || spindleRpm <= 0.0) {
      throw "CAM needs finite safe Z and positive spindle RPM";
    }
    if (!Math.isFinite(blendTolerance)
      || blendTolerance < 0.0) {
      throw "CAM blend tolerance must be finite and not negative";
    }
    this.blendTolerance = blendTolerance;
    if (!Math.isFinite(arcTolerance) || arcTolerance < 0.0) throw "CAM arc tolerance must be finite and not negative";
    if (!Math.isFinite(spindleSpinUpSeconds) || spindleSpinUpSeconds < 0) throw "Invalid spindle spin-up dwell";
    this.spindleSpinUpSeconds = spindleSpinUpSeconds;
    this.initialRetract = initialRetract;
    this.cutDirection = cutDirection;
    if (!Math.isFinite(approachClearance) || approachClearance <= 0) throw "Invalid CAM approach clearance";
    this.approachClearance = approachClearance;
    this.arcTolerance = arcTolerance;
    this.requestedSpindleRpm = spindleRpm;
    current = initial ?? Vec3(0.0, 0.0, 0.0);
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
      settings:materia.cam.CamSheetProfile.CamSheetProfileSettings):CamJob {
    require(contour, tool, bottom, feed);
    if (settings == null) throw "Sheet profile settings are required";
    final plan = CamSheetProfile.plan(contour, tool, settings);
    final skin:Float = settings.onionSkin ?? 0.0;
    if (!Math.isFinite(skin) || skin < 0 || bottom + skin >= contour.z) throw "Invalid onion-skin thickness";
    for (tab in plan.tabs) {
      if (bottom + tab.thickness >= contour.z) throw "Tabs must be thinner than the sheet";
    }
    final step:Float = settings.stepDown ?? 0.002;
    final levels = depthLevels(contour.z, bottom + skin, step);
    if (skin > 0 && settings.skinPass == true) levels.push(bottom);
    final entryFeed = checkedEntryFeed(feed, settings.plungeFeed);
    final direction = settings.direction ?? CamCutDirection.Climb;
    if (settings.spindleRpm != null) withSpindleSpeed(settings.spindleRpm);
    final span = nextSpan(settings.featureRef);
    selectTool(tool, span);
    for (i in 0...levels.length) {
      final level = levels[i];
      final prior = i == 0 ? contour.z : levels[i - 1];
      final pass = CamSheetProfile.pass(plan, level, prior, bottom, plan.rampLength > 0);
      final start = GeometryTools.pointAt(pass[0], 0);
      final leadIn = plan.leadRadius > 0 ? CamSheetProfile.lead(plan, start.z, direction, false) : null;
      final entry = leadIn == null ? start : GeometryTools.pointAt(leadIn, 0);
      rapidToSafeXY(entry.x, entry.y, span);
      approachFlush(entry.x, entry.y, prior, contour.z, entryFeed, span);
      feedTo(entry, entryFeed, span);
      if (leadIn != null) feedGeometry(leadIn, feed, span);
      for (g in pass) sheetGeometry(g, feed, entryFeed, span);
      // A ramp descends over its first run; finish the entire perimeter at this level.
      if (plan.rampLength > 0) {
        for (g in CamSheetProfile.pass(plan, level, level, bottom, false)) {
          sheetGeometry(g,
            feed,
            entryFeed,
            span);
        }
      }
      if (plan.leadRadius > 0) feedGeometry(CamSheetProfile.lead(plan, level, direction, true), feed, span);
      rapid(Vec3(current.x, current.y, safeZ), span);
    }
    return this;
  }

  function sheetGeometry(g:PathGeometry, feed:Float, plungeFeed:Float, span:Provenance):Void {
    final a = GeometryTools.pointAt(g, 0);
    final b = GeometryTools.pointAt(g, GeometryTools.length(g));
    final vertical = switch (g) {
      case Line(_, _):
        Math.abs(a.x - b.x) < 1e-12 && Math.abs(a.y - b.y) < 1e-12;
      case _:
        false;
    };
    var kind = MoveKind.Cut;
    if (b.z < a.z - 1e-12) kind = vertical ? MoveKind.Plunge : MoveKind.Ramp;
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
      ?options:CamCutOptions):CamJob {
    final stepDown = options?.stepDown ?? 0.002;
    final plungeFeed = options?.plungeFeed;
    final featureRef = options?.featureRef;
    if (low == null || high == null || high.x <= low.x
      || high.y <= low.y || Math.abs(low.z - high.z) > 1e-10 || !Math.isFinite(depth) || depth >= low.z
      || !Math.isFinite(feed) || feed <= 0 || !Math.isFinite(stepOver) || stepOver <= 0 || tool == null
      || stepOver > tool.diameter || safeZ <= low.z) {
      throw "Invalid surfacing rectangle or cutting parameters";
    }
    for (p in [low, high]) {
      if (!Math.isFinite(p.x)
        || !Math.isFinite(p.y) || !Math.isFinite(p.z)) {
        throw "Surfacing bounds must be finite";
      }
    }
    checkReach(tool, low.z - depth);
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    final span = nextSpan(featureRef);
    final levels = depthLevels(low.z, depth, stepDown);
    final rows = Math.ceil((high.y - low.y) / stepOver);
    if (rows > 100000) throw "Surfacing row limit exceeded";
    selectTool(tool, span);
    for (i in 0...levels.length) {
      final level = levels[i];
      final prior = i == 0 ? low.z : levels[i - 1];
      final left = low.x - tool.diameter / 2;
      final right = high.x + tool.diameter / 2;
      rapidToSafeXY(left, low.y, span);
      rapid(Vec3(left, low.y, Math.min(safeZ, prior + approachClearance)), span);
      feedTo(Vec3(left, low.y, level), entryFeed, span);
      for (row in 0...rows + 1) {
        final y = low.y + (high.y - low.y) * row / rows;
        final x = row % 2 == 0 ? right : left;
        feedTo(Vec3(current.x, y, level), feed, span);
        feedTo(Vec3(x, y, level), feed, span);
      }
      rapid(Vec3(current.x, current.y, safeZ), span);
    }
    return this;
  }

  /** Offset closed profile; `outside` and `inside` use the cutter radius. */
  public function profile(contour:CamContour,
      tool:Tool,
      depth:Float,
      feed:Float,
      side:String = "outside",
      stepDown:Float = 0.002,
      ?options:CamProfileOptions):CamJob {
    final plungeFeed = options?.plungeFeed;
    final featureRef = options?.featureRef;
    final startDepth = options?.startDepth;
    final contactHeight = options?.contactHeight;
    require(contour, tool, depth, feed);
    var radius = tool.diameter * 0.5;
    if (contactHeight != null) {
      if (!Math.isFinite(contactHeight) || contactHeight < 0
        || contactHeight > tool.profile().fluteLength()) {
        throw "Profile contact height must lie on the declared cutter";
      }
      if (contactHeight > 0) {
        radius = tool.profile().below(contactHeight).topRadius();
      }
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
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    if (side != "outside" && side != "inside" && side != "on") throw 'Unknown CAM profile side "$side"';
    final levels = depthLevels(startDepth ?? contour.z, depth, stepDown);
    if (side != "on") offsetPath(contour, radius, levels[0], side == "outside");
    final reliefs = side == "on" ? Array<Vec3>() : CamExactBoundary.reliefCenters(contour,
      radius,
      side == "outside");
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    for (index in 0...levels.length) {
      final level = levels[index];
      final prior = index == 0 ? (startDepth ?? contour.z) : levels[index - 1];
      cutReliefs(reliefs, level, entryFeed, span);
      final top = startDepth ?? contour.z;
      if (side == "on") cutLoop(contour, level, feed, entryFeed, span, prior, top);
      else cutOffset(contour, radius, {
        level: level,
        prior: prior,
        surface: top,
        feed: feed,
        plungeFeed: entryFeed,
        span: span
      }, side == "outside");
    }
    return this;
  }

  /** Profile a planar CAD face, completing each hole before releasing its outer edge. */
  public function profileFace(face:Face,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepDown:Float = 0.002,
      ?options:CamFaceOptions):CamJob {
    final unit = options?.unit ?? "mm";
    final chordToleranceMetres = options?.chordToleranceMetres ?? 0.00005;
    final plungeFeed = options?.plungeFeed;
    final boundaries = CamContour.fromFaceBoundaries(face, unit, chordToleranceMetres);
    final outer = boundaries[0];
    require(outer, tool, depth, feed);
    checkedEntryFeed(feed, plungeFeed);
    depthLevels(outer.z, depth, stepDown);
    offsetPath(outer, tool.diameter * 0.5, depth, true);
    for (i in 1...boundaries.length) {
      require(boundaries[i], tool, depth, feed);
      depthLevels(boundaries[i].z, depth, stepDown);
      offsetPath(boundaries[i], tool.diameter * 0.5, depth, false);
    }
    for (i in 1...boundaries.length) {
      profile(boundaries[i],
        tool,
        depth,
        feed,
        "inside",
        stepDown,
        {plungeFeed: plungeFeed, featureRef: faceRef(face)});
    }
    profile(outer, tool, depth, feed, "outside", stepDown, {plungeFeed: plungeFeed, featureRef: faceRef(face)});
    return this;
  }

  /** Clear a pocket with a separate plunge feed and ramps where spans allow. */
  public function pocket(contour:CamContour,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      stepDown:Float = 0.002,
      ?options:CamPocketOptions):CamJob {
    final plungeFeed = options?.plungeFeed;
    final featureRef = options?.featureRef;
    require(contour, tool, depth, feed);
    if (!Math.isFinite(stepOver) || stepOver <= 0.0
      || stepOver > tool.diameter) {
      throw "CAM pocket step-over must be positive and no larger than tool diameter";
    }
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    final levels = depthLevels(contour.z, depth, stepDown);
    final reliefs = CamExactBoundary.reliefCenters(contour, tool.diameter * 0.5, false);
    if (contour.exactBoundary != null && offsetPath(contour, tool.diameter * 0.5, levels[0], false).length == 0) {
      final span = nextSpan(featureRef);
      selectTool(tool, span);
      for (level in levels) cutReliefs(reliefs, level, entryFeed, span);
      return this;
    }
    if (hasConcaveCorner(contour)) {
      final radius = tool.diameter * 0.5;
      final passes = CamPocketPlanner.plan(contour, radius, stepOver);
      offsetPath(contour, radius, levels[0], false);
      final span = nextSpan(featureRef);
      selectTool(tool, span);
      for (index in 0...levels.length) {
        final level = levels[index];
        cutReliefs(reliefs, level, entryFeed, span);
        final prior = index == 0 ? contour.z : levels[index - 1];
        final cut:CamCutPass = {
          level: level,
          prior: prior,
          surface: contour.z,
          feed: feed,
          plungeFeed: entryFeed,
          span: span
        };
        cutPocketPasses(passes, cut, contour, [], radius);
        cutPocketBoundary(contour, radius, cut, false);
      }
      return this;
    }
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    var inset = tool.diameter * 0.5;
    var rounds = 0;
    final rings:Array<CamContour> = [];
    while (rounds < 10000) {
      var path:CamContour;
      try path = contour.inset(inset) catch (error:Exception) {
        final message = '$error';
        if (message.contains("exhausted") || message.contains("zero area")
          || message.contains("distinct vertices") || message.contains("self-intersects")) {
          break;
        }
        throw error;
      }
      rings.push(path);
      inset += stepOver;
      rounds++;
    }
    if (rounds == 0) throw "Tool does not fit inside CAM pocket";
    if (rounds >= 10000) throw "CAM pocket exceeds 10000 clearing rings";
    for (index in 0...levels.length) {
      final level = levels[index];
      cutReliefs(reliefs, level, entryFeed, span);
      final prior = index == 0 ? contour.z : levels[index - 1];
      final cut:CamCutPass = {
        level: level,
        prior: prior,
        surface: contour.z,
        feed: feed,
        plungeFeed: entryFeed,
        span: span
      };
      for (ring in 0...rings.length) cutPocketRing(rings[ring], cut, ring == 0);
    }
    return this;
  }

  /** Clear a face around its internal islands, then finish every boundary. */
  public function pocketFace(face:Face,
      tool:Tool,
      depth:Float,
      feed:Float,
      stepOver:Float,
      stepDown:Float = 0.002,
      ?options:CamFaceOptions):CamJob {
    final unit = options?.unit ?? "mm";
    final chordToleranceMetres = options?.chordToleranceMetres ?? 0.00005;
    final plungeFeed = options?.plungeFeed;
    final boundaries = CamContour.fromFaceBoundaries(face, unit, chordToleranceMetres);
    return pocketContours(boundaries[0],
      boundaries.slice(1),
      tool,
      depth,
      feed,
      stepOver,
      {stepDown: stepDown, plungeFeed: plungeFeed, featureRef: faceRef(face)});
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
      ?options:CamCutOptions):CamJob {
    final stepDown = options?.stepDown ?? 0.002;
    final plungeFeed = options?.plungeFeed;
    final featureRef = options?.featureRef;
    if (islands == null) throw "CAM pocket needs an island contour list";
    if (islands.length == 0) {
      return pocket(outer, tool, depth, feed, stepOver, stepDown, {plungeFeed: plungeFeed, featureRef: featureRef});
    }
    require(outer, tool, depth, feed);
    if (!Math.isFinite(stepOver) || stepOver <= 0.0
      || stepOver > tool.diameter) {
      throw "CAM pocket step-over must be positive and no larger than tool diameter";
    }
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    final radius = tool.diameter * 0.5;
    final levels = depthLevels(outer.z, depth, stepDown);
    for (island in islands) {
      require(island, tool, depth, feed);
      if (Math.abs(island.z - outer.z) > 1e-8) throw "CAM pocket boundaries must share a work plane";
    }
    final passes = CamPocketPlanner.plan(outer, radius, stepOver, islands);
    final outerPath = offsetPath(outer, radius, levels[0], false);
    for (island in islands) {
      GeometryOffset.validateProfile(island.vertices, outerPath, radius, false);
      final islandPath = offsetPath(island, radius, levels[0], true);
      GeometryOffset.validateProfile(outer.vertices, islandPath, radius, true);
      for (other in islands) {
        if (other != island) {
          GeometryOffset.validateProfile(other.vertices,
            islandPath,
            radius,
            false);
        }
      }
    }
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    for (index in 0...levels.length) {
      final level = levels[index];
      final prior = index == 0 ? outer.z : levels[index - 1];
      final cut:CamCutPass = {
        level: level,
        prior: prior,
        surface: outer.z,
        feed: feed,
        plungeFeed: entryFeed,
        span: span
      };
      cutPocketPasses(passes, cut, outer, islands, radius);
      for (island in islands) cutPocketBoundary(island, radius, cut, true);
      cutPocketBoundary(outer, radius, cut, false);
    }
    return this;
  }

  function cutPocketPasses(passes:Array<CamPocketPlanner.CamPocketPass>,
      cut:CamCutPass,
      contour:CamContour,
      islands:Array<CamContour>,
      radius:Float):Void {
    var first = true;
    for (pass in passes) {
      final forward = cutDirection != CamCutDirection.Conventional;
      final start = Vec3(forward ? pass.left : pass.right, pass.y, cut.level);
      final end = Vec3(forward ? pass.right : pass.left, pass.y, cut.level);
      final local = !first && CamPocketPlanner.canLink(contour, islands, radius, current, start);
      if (local) {
        final z = Math.min(safeZ, cut.prior + approachClearance);
        rapid(Vec3(current.x, current.y, z), cut.span);
        feedTo(Vec3(start.x, start.y, z), cut.feed, cut.span);
      }
      enterPocket(start, end, cut, local, true);
      feedTo(end, cut.feed, cut.span);
      first = false;
    }
    rapid(Vec3(current.x, current.y, safeZ), cut.span);
  }

  function cutPocketRing(contour:CamContour, cut:CamCutPass, flush:Bool):Void {
    if (cutDirection != null && ((contour.signedArea > 0) != (cutDirection == CamCutDirection.Climb))) {
      final reversed = contour.vertices.copy();
      reversed.reverse();
      contour = CamContour(reversed);
    }
    final first = contour.vertices[0];
    final next = contour.vertices[1];
    final start = Vec3(first.x, first.y, cut.level);
    enterPocket(start, Vec3(next.x, next.y, cut.level), cut, false, flush);
    for (i in 1...contour.vertices.length) {
      final point = contour.vertices[i];
      feedTo(Vec3(point.x, point.y, cut.level), cut.feed, cut.span);
    }
    feedTo(start, cut.feed, cut.span);
    rapid(Vec3(start.x, start.y, safeZ), cut.span);
  }

  /**
   * Descends at (x, y) to `approachClearance` above `prior`, the floor the previous level left. A cutter on its own
   * offset path stands flush against the wall the earlier levels cut from `surface` down to `prior`, and a rapid
   * there grazes it with any drive displacement, so it rapids only to the clearance above `surface` and plunges the rest
   * at `entryFeed`.
   */
  function approachFlush(x:Float, y:Float, prior:Float, surface:Float, entryFeed:Float, span:Provenance):Void {
    final top = Math.min(safeZ, Math.max(prior, surface) + approachClearance);
    final low = Math.min(safeZ, prior + approachClearance);
    rapid(Vec3(x, y, top), span);
    if (low < top - 1e-12) feedTo(Vec3(x, y, low), entryFeed, span);
  }

  function cutPocketBoundary(contour:CamContour, radius:Float, cut:CamCutPass, outside:Bool):Void {
    final path = offsetPath(contour, radius, cut.level, outside);
    final start = GeometryTools.pointAt(path[0], 0.0);
    // A chord across an arc can enter the retained island. Only a straight
    // boundary supports the existing linear entry ramp; arcs enter vertically.
    final next = switch path[0] {
      case Line(_, end):
        end;
      case _:
        start;
    };
    enterPocket(start, next, {
      level: cut.level,
      prior: cut.prior,
      surface: contour.z,
      feed: cut.feed,
      plungeFeed: cut.plungeFeed,
      span: cut.span
    }, false, true);
    for (geometry in path) feedGeometry(geometry, cut.feed, cut.span);
    rapid(Vec3(start.x, start.y, safeZ), cut.span);
  }

  /** Approach above stock, then ramp and retrace or plunge at its own feed. `flush` entries start on the pass that
   * runs along the pocket's wall; see `approachFlush`. */
  function enterPocket(start:Vec3,
      firstEnd:Vec3,
      cut:CamCutPass,
      localLink:Bool = false,
      flush:Bool = false):Void {
    if (!localLink) rapidToSafeXY(start.x, start.y, cut.span);
    if (flush) approachFlush(start.x, start.y, cut.prior, cut.surface, cut.plungeFeed, cut.span);
    else rapid(Vec3(start.x, start.y, Math.min(safeZ, cut.prior + approachClearance)), cut.span);
    feedTo(Vec3(start.x, start.y, cut.prior), cut.plungeFeed, cut.span);
    final drop = cut.prior - start.z;
    final slope = Math.min(0.1, cut.plungeFeed / cut.feed);
    final run = drop / slope;
    final dx = firstEnd.x - start.x;
    final dy = firstEnd.y - start.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (cutDirection == null && drop > 1e-10 && run <= length + 1e-12) {
      final fraction = Math.min(1.0, run / length);
      final rampEnd = Vec3(start.x + dx * fraction, start.y + dy * fraction, start.z);
      feedTo(rampEnd, cut.feed, cut.span);
      // The ramp leaves a shallow wedge. Recut it at the requested depth.
      feedTo(start, cut.feed, cut.span);
    } else {
      feedTo(start, cut.plungeFeed, cut.span);
    }
  }

  static function checkedEntryFeed(feed:Float, requested:Null<Float>):Float {
    final value:Float = requested ?? feed * 0.25;
    if (!Math.isFinite(value)
      || value <= 0.0 || value > feed) {
      throw "CAM plunge feed must be positive and no greater than cutting feed";
    }
    return value;
  }

  static function hasConcaveCorner(contour:CamContour):Bool {
    final vertices = contour.vertices;
    final orientation = contour.signedArea > 0.0 ? 1.0 : -1.0;
    for (i in 0...vertices.length) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      final c = vertices[(i + 2) % vertices.length];
      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final bcx = c.x - b.x;
      final bcy = c.y - b.y;
      final turn = orientation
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
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(Vec3(hole.x, hole.y, retractZ), span);
      var prior = hole.z;
      final increment = peckDepth == 0 ? hole.z - depth : peckDepth;
      if ((hole.z - depth) / increment > 10000) throw "Drill exceeds peck count limit";
      while (prior > depth + 1e-12) {
        final next = Math.max(depth, prior - increment);
        rapid(Vec3(hole.x, hole.y, Math.min(retractZ, prior + approachClearance)), span);
        feedTo(Vec3(hole.x, hole.y, next), feed, span);
        rapid(Vec3(hole.x, hole.y, retractZ), span);
        prior = next;
      }
      rapid(Vec3(hole.x, hole.y, safeZ), span);
    }
    return this;
  }

  /**
    Turns rotary `joint` to `position` (radians) with the tool at or above safe Z. A 3+1 job's work origin lies on the
    rotary axis, so its coordinates stay and the part turns under them; `safeZ` has to clear everything that turns.
   **/
  public function index(joint:String, position:Float, ?featureRef:String):CamJob {
    if (joint == null || joint.length == 0
      || !Math.isFinite(position)) {
      throw "CAM index needs a rotary joint and a finite position";
    }
    if (indexed.get(joint) == position) return this;
    final span = nextSpan(featureRef);
    if (current.z < safeZ) rapid(Vec3(current.x, current.y, safeZ), span);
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
      || !Math.isFinite(rpm) || rpm <= 0) {
      throw "CAM tapping needs a positive pitch and speed";
    }
    final feed = pitch * rpm / 60;
    checkHoles(holes, tool, depth, retractZ, feed);
    withSpindleSpeed(rpm);
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(Vec3(hole.x, hole.y, retractZ), span);
      feedTo(Vec3(hole.x, hole.y, depth), feed, span);
      ops.push(ToolpathOp.Spindle(CounterClockwise, rpm, span));
      feedTo(Vec3(hole.x, hole.y, retractZ), feed, span);
      ops.push(ToolpathOp.Spindle(Clockwise, rpm, span));
      rapid(Vec3(hole.x, hole.y, safeZ), span);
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
    final span = nextSpan(featureRef);
    selectTool(tool, span);
    for (hole in holes) {
      rapidToSafeXY(hole.x, hole.y, span);
      rapid(Vec3(hole.x, hole.y, retractZ), span);
      feedTo(Vec3(hole.x, hole.y, depth), feed, span);
      feedTo(Vec3(hole.x, hole.y, retractZ), feed, span);
      rapid(Vec3(hole.x, hole.y, safeZ), span);
    }
    return this;
  }

  function checkHoles(holes:Array<Vec3>, tool:Tool, depth:Float, retractZ:Float, feed:Float):Void {
    if (holes == null || holes.length == 0 || tool == null || !Math.isFinite(depth) || !Math.isFinite(retractZ)
      || !Math.isFinite(feed) || feed <= 0.0) {
      throw "CAM hole cycle needs holes, tool, depth, retract and feed";
    }
    for (hole in holes) {
      if (hole == null || !Math.isFinite(hole.x) || !Math.isFinite(hole.y) || !Math.isFinite(hole.z) || depth >= hole.z
        || retractZ < hole.z || safeZ < retractZ) {
        throw "CAM hole depth and retract must lie below safe Z";
      }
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
      || feed <= 0.0) {
      throw "CAM waterline needs levels, a tool and a feed";
    }
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    final span = nextSpan(featureRef);
    var started = false;
    for (level in levels) {
      for (loop in level.loops) {
        final start = GeometryTools.pointAt(loop.path[0], 0.0);
        if (Math.abs(start.z - level.z) > 1e-9 || level.prior >= safeZ
          || level.z >= level.prior) {
          throw "CAM waterline loop lies off its level or above safe Z";
        }
        if (!started) {
          selectTool(tool, span);
          started = true;
        }
        final entry = loop.entry;
        if (loop.linked && Math.abs(current.z - level.z) <= 1e-12) {
          feedTo(start, feed, span);
        }
        else {
          final down = entry ?? start;
          rapidToSafeXY(down.x, down.y, span);
          if (loop.guarded != true) {
            rapid(Vec3(down.x, down.y, Math.min(safeZ, level.prior + approachClearance)),
              span);
          }
          feedTo(down, entryFeed, span);
          if (entry != null) feedTo(start, feed, span);
        }
        for (geometry in loop.path) feedGeometry(geometry, feed, span);
      }
    }
    if (started) rapid(Vec3(current.x, current.y, safeZ), span);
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
      || feed <= 0.0) {
      throw "CAM projection pass needs paths, a tool and a feed";
    }
    final entryFeed = checkedEntryFeed(feed, plungeFeed);
    final span = nextSpan(featureRef);
    var started = false;
    for (path in paths) {
      final points = path.points;
      if (points.length < 2 || !Math.isFinite(path.above)
        || path.above < 0) {
        throw "CAM projection path needs two points and its stock";
      }
      final start = points[0];
      if (start.z + path.above >= safeZ) throw "CAM projection path lies above safe Z";
      if (!started) {
        selectTool(tool, span);
        started = true;
      }
      rapidToSafeXY(start.x, start.y, span);
      rapid(Vec3(start.x, start.y, start.z + path.above + approachClearance), span);
      feedTo(start, entryFeed, span);
      for (k in 1...points.length) feedGeometry(PathGeometry.Line(points[k - 1], points[k]), feed, span);
    }
    if (started) rapid(Vec3(current.x, current.y, safeZ), span);
    return this;
  }

  /**
    Ends the program with the spindle stopped at `machinePosition`, the
    controlled point in machine coordinates (G53): first straight up to its
    height, then across. A robot-tended machine parks there for loading.
   **/
  public function endAt(machinePosition:Vec3):CamJob {
    if (machinePosition == null || !Math.isFinite(machinePosition.x) || !Math.isFinite(machinePosition.y)
      || !Math.isFinite(machinePosition.z)) {
      throw "CAM end position must be finite";
    }
    endPosition = machinePosition;
    return this;
  }

  public function finish(?setup:Setup):ToolpathProgram {
    if (ops.length == 0) throw "CAM job has no operations";
    final result = ArcFitting.fit(ops, arcTolerance);
    final endSpan = Provenance.cam(operationNumber + 1);
    final placed = setup ?? Setup("1", Vec3(0.0, 0.0, 0.0));
    result.push(ToolpathOp.Spindle(Off, 0.0, endSpan));
    if (initialRetract || activeLength > 0) result.push(ToolpathOp.ToolLengthOffset(0, 0.0, endSpan));
    final end = endPosition;
    if (end != null) {
      final origin = placed.workOrigin;
      final here = Vec3(current.x + origin.x, current.y + origin.y, current.z + origin.z + activeLength);
      if (end.z < here.z - 1e-12) throw "CAM end position is below the last retract";
      final raised = Vec3(here.x, here.y, end.z);
      final parkSpan = Provenance.cam(operationNumber + 1, "end-position");
      result.push(ToolpathOp.MachineMove(MoveKind.Rapid, PathGeometry.Line(here, raised), 0.0, 0.0, parkSpan));
      result.push(ToolpathOp.MachineMove(MoveKind.Rapid, PathGeometry.Line(raised, end), 0.0, 0.0, parkSpan));
    }
    result.push(ToolpathOp.End(endSpan));
    final library = ToolLibrary();
    for (tool in tools) library.set(tool);
    if (setup != null) result.unshift(ToolpathOp.SetSetup(placed.id, Provenance.cam(0)));
    return ToolpathProgram(result, library, [placed]);
  }

  function cutLoop(contour:CamContour,
      depth:Float,
      feed:Float,
      plungeFeed:Float,
      span:Provenance,
      prior:Float,
      surface:Float):Void {
    if (cutDirection != null && ((contour.signedArea > 0) != (cutDirection == CamCutDirection.Climb))) {
      final vertices = contour.vertices.copy();
      vertices.reverse();
      contour = CamContour(vertices);
    }
    final first = contour.vertices[0];
    rapidToSafeXY(first.x, first.y, span);
    approachFlush(first.x, first.y, prior, surface, plungeFeed, span);
    feedTo(Vec3(first.x, first.y, depth), plungeFeed, span);
    for (i in 1...contour.vertices.length) {
      final next = contour.vertices[i];
      feedTo(Vec3(next.x, next.y, depth), feed, span);
    }
    feedTo(Vec3(first.x, first.y, depth), feed, span);
    rapid(Vec3(first.x, first.y, safeZ), span);
  }

  function cutOffset(contour:CamContour, radius:Float, cut:CamCutPass, outside:Bool):Void {
    final path = offsetPath(contour, radius, cut.level, outside);
    if (path.length == 0) return;
    final first = GeometryTools.pointAt(path[0], 0.0);
    rapidToSafeXY(first.x, first.y, cut.span);
    approachFlush(first.x, first.y, cut.prior, cut.surface, cut.plungeFeed, cut.span);
    feedTo(first, cut.plungeFeed, cut.span);
    for (geometry in path) feedGeometry(geometry, cut.feed, cut.span);
    rapid(Vec3(first.x, first.y, safeZ), cut.span);
  }

  function offsetPath(contour:CamContour, radius:Float, depth:Float, outside:Bool):Array<PathGeometry> {
    final path = contour.exactBoundary == null ? GeometryOffset.profile(contour.vertices,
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
        final next = GeometryTools.pointAt(g, GeometryTools.length(g) * i / 16);
        area += previous.x * next.y - next.x * previous.y;
        previous = next;
      }
    }
    final ccw = (cutDirection == CamCutDirection.Climb) != outside;
    if ((area > 0) == ccw) return path;
    final result:Array<PathGeometry> = [];
    for (index in 0...path.length) {
      switch path[path.length - index - 1] {
        case Line(a, b):
          result.push(Line(b, a));
        case Arc(center, radius, start, sweep):
          result.push(Arc(center, radius, start + sweep, -sweep));
        case _:
          throw "CAM ring direction needs planar line/arc geometry";
      }
    }
    return result;
  }

  function cutReliefs(centers:Array<Vec3>, depth:Float, feed:Float, span:Provenance):Void {
    for (center in centers) {
      rapidToSafeXY(center.x, center.y, span);
      rapid(Vec3(center.x, center.y, Math.min(safeZ, center.z + approachClearance)), span);
      feedTo(Vec3(center.x, center.y, depth), feed, span);
      rapid(Vec3(center.x, center.y, safeZ), span);
    }
  }

  function rapid(target:Vec3, span:Provenance):Void {
    if (current.distanceTo(target) > 1e-12) {
      var kind = MoveKind.Rapid;
      if (target.z > current.z + 1e-12) kind = MoveKind.Retract;
      else if (Math.abs(target.z - current.z) <= 1e-12) kind = MoveKind.Link;
      ops.push(ToolpathOp.Move(kind, PathGeometry.Line(current, target), 0.0, 0.0, span));
    }
    current = target;
  }

  function rapidToSafeXY(x:Float, y:Float, span:Provenance):Void {
    rapid(Vec3(current.x, current.y, safeZ), span);
    rapid(Vec3(x, y, safeZ), span);
  }

  function feedTo(target:Vec3, speed:Float, span:Provenance):Void {
    if (current.distanceTo(target) > 1e-12) {
      var kind = MoveKind.Cut;
      if (target.z < current.z - 1e-12) {
        kind = (Math.abs(target.x - current.x) <= 1e-12
          && Math.abs(target.y - current.y) <= 1e-12) ? MoveKind.Plunge : MoveKind.Ramp;
      }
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
    current = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
  }

  function selectTool(tool:Tool, span:Provenance):Void {
    var known = false;
    for (used in tools) {
      if (used.number == tool.number) {
        if (used != tool) throw 'CAM job uses two different tools numbered ${tool.number}';
        known = true;
      }
    }
    if (!known) tools.push(tool);
    if (selectedTool != tool.number) {
      // The first tool is loaded where the job starts, which must be clear: no
      // move is safe before the tool's length is known. Later changes retract
      // far enough that neither tool's tip comes below safe Z.
      if (selectedTool >= 0) {
        rapid(Vec3(current.x, current.y, safeZ + Math.max(0.0, tool.length - activeLength)), span);
        ops.push(ToolpathOp.Spindle(Off, 0.0, span));
      }
      ops.push(ToolpathOp.ToolChange(tool.number, span));
      // A measured tool is programmed at its tip through G43; an unmeasured
      // one at the gauge line. The spindle has not moved, so its programmed
      // Z shifts by the change in offset.
      if (tool.length > 0.0 || activeLength > 0.0) {
        ops.push(ToolpathOp.ToolLengthOffset(tool.length > 0.0 ? tool.number : 0, tool.length, span));
        current = Vec3(current.x, current.y, current.z + activeLength - tool.length);
        activeLength = tool.length;
      } else if (selectedTool < 0 && initialRetract) {
        ops.push(ToolpathOp.ToolLengthOffset(0, 0.0, span));
      }
      if (selectedTool < 0 && initialRetract) {
        final target = Vec3(current.x, current.y, safeZ);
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
    final count = Math.ceil((surface - depth) / stepDown);
    if (count < 1 || count > 10000) throw "CAM cut needs 1..10000 depth levels";
    return [for (level in 1...(count + 1)) Math.max(depth, surface - level * stepDown)];
  }

  static function faceRef(face:Face):Null<String> return face.index < 0 ? null : 'face:${face.index}';

  function nextSpan(?featureRef:String):Provenance return Provenance.cam(++operationNumber, featureRef);

  function checkReach(tool:Tool, depth:Float):Void {
    if (tool.fluteLength != null && depth > tool.fluteLength + 1e-10) throw "CAM depth exceeds flute length";
    if (tool.stickOut != null
      && depth + approachClearance > tool.stickOut + 1e-10) {
      throw "CAM depth exceeds tool stick-out";
    }
  }

  function require(contour:CamContour, tool:Tool, depth:Float, feed:Float):Void {
    if (contour == null
      || tool == null || tool.diameter <= 0.0 || !Math.isFinite(depth) || depth >= contour.z || !Math.isFinite(feed)
      || feed <= 0.0 || safeZ <= contour.z) {
      throw "CAM cut needs a contour, cutter, depth, feed and safe Z";
    }
    checkReach(tool, contour.z - depth);
  }
}

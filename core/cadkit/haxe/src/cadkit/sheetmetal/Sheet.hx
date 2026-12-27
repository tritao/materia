package cadkit.sheetmetal;

import drawingkit.dxf.Segment;

import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.sheetmetal.BendSeam.SeamInterval;
import cadkit.sheetmetal.process.BendProcessResult;
import materia.sheetmetal.BoundaryOrigin;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;
import std.collections.ReadonlyArray;

/** One sheet graph owns identities and dimensions; solids and flat patterns are derived from it. */
class Sheet {
  public final material:SheetMaterial;
  public final placement:Location;
  final wallData:Array<Wall>;
  final bendData:Array<Bend>;
  final ripData:Array<Rip>;

  public function new(material:SheetMaterial, ?placement:Location) {
    this.material = material;
    this.placement = placement ?? Location.identity();
    wallData = [];
    bendData = [];
    ripData = [];
  }
  public function thickness():Float {
    return material.thickness;
  }
  /** Isolated editable graph, sharing only immutable material, outlines and connection records. */
  public function copy():Sheet {
    var result = new Sheet(material, placement);
    for (wall in wallData) result.wallData.push(wall);
    for (bend in bendData) result.bendData.push(bend);
    for (rip in ripData) result.ripData.push(rip);
    return result;
  }
  public function walls():ReadonlyArray<Wall> {
    return wallData;
  }
  public function bends():ReadonlyArray<Bend> {
    return bendData;
  }
  public function rips():ReadonlyArray<Rip> {
    return ripData;
  }
  /** The graph never allocates: every identity comes from the authoring `SheetIdentityLedger`. */
  public function addWall(id:Int, outline:WallOutline):Wall {
    if (id <= 0 || id == 2147483647) {
      throw new SheetDiagnosis("sheet.invalid-wall-identity",
        "Wall identity is outside the supported range");
    }
    for (wall in wallData) {
      if (wall.id == id) {
        throw new SheetDiagnosis("sheet.duplicate-wall-identity",
          "Wall identity already belongs to this sheet",
          ["wall:" + id]);
      }
    }
    var result = new Wall(id, outline);
    wallData.push(result);
    return result;
  }
  public function wall(id:Int):Wall {
    for (w in wallData) {
      if (w.id == id) return w;
    }
    throw new SheetDiagnosis("sheet.missing-wall", "Wall does not belong to this sheet", ["wall:" + id]);
  }
  public function bend(id:Int):Bend {
    for (b in bendData) {
      if (b.id == id) return b;
    }
    throw new SheetDiagnosis("sheet.missing-bend", "Bend does not belong to this sheet", ["bend:" + id]);
  }
  /** One ledger-owned bend identity, never derived from upstream output count. */
  public function addBend(id:Int,
      wallA:Int, edgeA:WallEdge, wallB:Int, edgeB:WallEdge, angle:Float, radius:Float):Bend {
    validateNewBendIdentity(id);
    return appendConnection(new Bend(id,
      wallA,
      BendAttachment.fromOutline(wall(wallA).outline, edgeA),
      wallB,
      BendAttachment.fromOutline(wall(wallB).outline, edgeB),
      angle,
      radius));
  }
  /** Restore nominal seams directly: cuts may have replaced their original contour indexes. */
  public function insertConnection(connection:Bend):Bend {
    if (connection == null) throw new SheetDiagnosis("sheet.invalid-bend", "A nominal bend connection is required");
    validateNewBendIdentity(connection.id);
    return appendConnection(connection);
  }
  function validateNewBendIdentity(id:Int):Void {
    if (id <= 0 || id == 2147483647) {
      throw new SheetDiagnosis("sheet.invalid-bend-identity",
        "Bend identity is outside the supported range");
    }
    for (bend in bendData) {
      if (bend.id == id) {
        throw new SheetDiagnosis("sheet.duplicate-bend-identity",
          "Bend identity already belongs to this sheet",
          ["bend:" + id]);
      }
    }
  }
  function appendConnection(result:Bend):Bend {
    validateBend(result);
    for (b in bendData) {
      if (uses(b,
        result.wallA, result.edgeA.identity)
        || uses(b, result.wallB, result.edgeB.identity)) {
        throw new SheetDiagnosis("sheet.bend-edge-in-use",
          "A boundary segment can belong to only one bend",
          ["bend:" + b.id]);
      }
    }
    bendData.push(result);
    return result;
  }
  static function uses(b:Bend, wall:Int, identity:String):Bool {
    return (b.wallA == wall && b.edgeA.identity == identity) || (b.wallB == wall && b.edgeB.identity == identity);
  }
  function validateBend(b:Bend):Void {
    BendDimensions.validate(thickness(), b.radius, b.angle);
    if (b.wallA == b.wallB || b.angle == 0) {
      throw new SheetDiagnosis("sheet.bend-edge-mismatch",
        "A bend needs different walls and a nonzero target angle",
        ["bend:" + b.id]);
    }
    wall(b.wallA);
    wall(b.wallB);
    var a = b.edgeA.span;
    var c = b.edgeB.span;
    if (!a.isLine() || !c.isLine()
      || Math.abs(a.length() - c.length()) > 1e-8) {
      throw new SheetDiagnosis("sheet.bend-edge-mismatch",
        "Bend edges must be straight and of equal length",
        ["bend:" + b.id]);
    }
  }
  function validateMaterial(b:Bend):Void {
    var a = BendSeam.intervals(wall(b.wallA).outline, b.edgeA.span, true);
    var c = BendSeam.intervals(wall(b.wallB).outline, b.edgeB.span, true);
    var bridge = true;
    var regionA:Array<SeamInterval> = [new SeamInterval(0, 1)];
    var regionB:Array<SeamInterval> = [new SeamInterval(0, 1)];
    if (b.hasCuts()) {
      bridge = false;
      regionA = [];
      regionB = [];
      var allowance = bendAllowance(b);
      var width = b.edgeA.span.length();
      var seamA = Segment.line(new Vec2(0, 0), new Vec2(0, width));
      var seamB = Segment.line(new Vec2(allowance, width), new Vec2(allowance, 0));
      for (region in b.materialRegions(allowance)) {
        var partA = BendSeam.intervals(region, seamA, false);
        var partB = BendSeam.intervals(region, seamB, false);
        if (partA.length == 0
          && (isRipped(b.id) || partB.length == 0)) {
          throw new SheetDiagnosis("sheet.cut-isolated-bend-patch",
            "Cut leaves bend material detached from its walls",
            ["bend:" + b.id, region.identity(0, 0)]);
        }
        if (partA.length > 0 && partB.length > 0) bridge = true;
        for (interval in partA) regionA.push(interval);
        for (interval in partB) regionB.push(interval);
      }
      regionA = BendSeam.union(regionA);
      regionB = BendSeam.union(regionB);
    }
    if (a.length == 0
      || regionA.length == 0 || (!isRipped(b.id) && (c.length == 0 || regionB.length == 0))) {
      throw new SheetDiagnosis("sheet.cut-seam-disconnected",
        "Bend material has no connection at its nominal seam",
        ["bend:" + b.id]);
    }
    if (!isRipped(b.id) && !bridge) {
      throw new SheetDiagnosis("sheet.cut-bend-disconnected",
        "Cut removes every material bridge across an active bend",
        ["bend:" + b.id]);
    }
    if (!BendSeam.matches(a, regionA)
      || (!isRipped(b.id) && !BendSeam.matches(c, regionB))) {
      throw new SheetDiagnosis("sheet.cut-seam-mismatch",
        "Wall and bend material intervals differ at their shared seam",
        ["bend:" + b.id]);
    }
  }
  public function updateWall(id:Int, outline:WallOutline):Wall {
    var previous = wall(id);
    var result = new Wall(id, outline);
    var index = wallData.indexOf(previous);
    wallData[index] = result;
    var previousBends = bendData.copy();
    try {
      for (i in 0...bendData.length) {
        var b = bendData[i];
        if (b.wallA != id && b.wallB != id) continue;
        var a = b.wallA == id ? remappedEdge(previous.outline, outline, b.edgeA, b.id) : b.edgeA;
        var c = b.wallB == id ? remappedEdge(previous.outline, outline, b.edgeB, b.id) : b.edgeB;
        var replacement = new Bend(b.id, b.wallA, a, b.wallB, c, b.angle, b.radius, b.cutTools());
        validateBend(replacement);
        bendData[i] = replacement;
      }
    } catch (error:Exception) {
      wallData[index] = previous;
      for (i in 0...previousBends.length) bendData[i] = previousBends[i];
      throw error;
    }
    return result;
  }
  static function remappedEdge(previous:WallOutline,
      next:WallOutline, attachment:BendAttachment, bend:Int):BendAttachment {
    var before = previous.identities();
    var intact = false;
    for (i in 0...before.length) {
      for (j in 0...before[i].length) {
        if (before[i][j] == attachment.identity) {
          var segment = previous.segment(i, j);
          intact = segment.isLine()
            && segment.start.distanceTo(attachment.span.start) < 1e-8
            && segment.end.distanceTo(attachment.span.end) < 1e-8;
        }
      }
    }
    // An interrupted seam is a nominal datum; a material-contour edit cannot redefine it.
    if (!intact) return attachment;
    var identities = next.identities();
    for (i in 0...identities.length) {
      for (j in 0...identities[i].length) {
        if (identities[i][j]
          == attachment.identity) {
          return new BendAttachment(attachment.identity,
            next.segment(i, j));
        }
      }
    }
    throw new SheetDiagnosis("sheet.bend-edge-removed",
      "Wall edit removed an edge belonging to a bend",
      ["bend:" + bend, attachment.identity]);
  }
  /** Change only material contours; attachment datums remain owned by their bends. */
  public function updateWallMaterial(id:Int, outline:WallOutline):Wall {
    var previous = wall(id);
    var result = new Wall(id, outline);
    wallData[wallData.indexOf(previous)] = result;
    return result;
  }
  public function updateBend(id:Int, angle:Float, radius:Float):Bend {
    var previous = bend(id);
    var result = new Bend(id,
      previous.wallA,
      previous.edgeA,
      previous.wallB,
      previous.edgeB,
      angle,
      radius,
      previous.cutTools());
    validateBend(result);
    bendData[bendData.indexOf(previous)] = result;
    return result;
  }
  /** Add an exact developed-region cut; the strip's nominal seam datums remain fixed. */
  public function cutBend(id:Int, region:WallOutline, owner:String, ?origin:BoundaryOrigin):Bend {
    var previous = bend(id);
    var cuts = previous.cutTools().concat([new BendCut(region, owner, origin)]);
    var result = new Bend(id,
      previous.wallA,
      previous.edgeA,
      previous.wallB,
      previous.edgeB,
      previous.angle,
      previous.radius,
      cuts);
    bendData[bendData.indexOf(previous)] = result;
    return result;
  }
  public function rip(id:Int):Rip {
    var b = bend(id);
    if (isRipped(b.id)) throw new SheetDiagnosis("sheet.already-ripped", "Bend is already cut", ["bend:" + id]);
    var result = new Rip(id);
    ripData.push(result);
    return result;
  }
  public function isRipped(id:Int):Bool {
    for (r in ripData) {
      if (r.bend == id) return true;
    }
    return false;
  }
  public function cutHole(id:Int, loop:Array<Segment>):Wall {
    return updateWall(id, wall(id).outline.withHole(loop));
  }
  public function bendAllowance(b:Bend):Float {
    var current = bend(b.id);
    return BendDimensions.allowance(material, current.radius, current.angle);
  }
  public function flat():SheetState {
    var result = new SheetState();
    for (b in bendData) result.set(b.id, 0);
    return result;
  }
  public function folded():SheetState {
    var result = new SheetState();
    for (b in bendData) result.set(b.id, b.angle);
    return result;
  }

  /** Outward X, edge tangent Y, side-A normal Z. Child attachment uses the opposite tangent. */
  public static function edgeFrame(s:Segment, child:Bool = false):Location {
    if (!s.isLine()) throw new SheetDiagnosis("sheet.bend-edge-mismatch", "An arc cannot be a bend edge");
    var tangent = new Vector(s.end.x - s.start.x, s.end.y - s.start.y, 0).normalized();
    var p = child ? s.end : s.start;
    var outward = tangent.cross(Vector.Z());
    return new Location(new Plane(new Vector(p.x, p.y, 0), child ? outward.scale(-1) : outward, Vector.Z()));
  }
  function localZone(b:Bend, angle:Float):BendZone {
    var allowance = bendAllowance(b);
    var neutralOffset = allowance / Math.abs(b.angle) - b.radius;
    var edge = b.edgeA.span;
    return new BendZone(b.id, edgeFrame(edge), angle, allowance, edge.length(), thickness(), neutralOffset);
  }
  function relative(b:Bend, angle:Float):Location {
    return localZone(b, angle).endFrame().compose(edgeFrame(b.edgeB.span, true).inverse());
  }
  static function wallFrame(frames:Map<Int, Location>, id:Int):Location {
    var result = frames.get(id);
    if (result == null) throw new SheetDiagnosis("sheet.missing-wall", "Wall has no evaluated frame", ["wall:" + id]);
    return result;
  }

  /** Refuse a process result that would not load this bend while conserving its authored blank. */
  public function checkStroke(bendId:Int, process:BendProcessResult):Void {
    var active = bend(bendId), refs = ["bend:" + bendId];
    if (isRipped(bendId)) {
      throw new SheetDiagnosis("sheet.ripped-stroke",
        "A ripped bend cannot carry a manufacturing stroke", refs);
    }
    if (!Math.isFinite(process.targetAngle) || !Math.isFinite(process.loadedAngle)
      || !Math.isFinite(process.innerRadius) || !Math.isFinite(process.loadedRadius)) {
      throw new SheetDiagnosis("sheet.stroke-nonfinite", "Stroke process angles and radii must be finite", refs);
    }
    if (Math.abs(process.targetAngle - active.angle) > 1e-8) {
      throw new SheetDiagnosis("sheet.stroke-target",
        "The stroke process targets a different angle than the bend", refs);
    }
    if (process.loadedAngle * active.angle <= 0 || Math.abs(process.loadedAngle) < Math.abs(active.angle)
      || Math.abs(process.loadedAngle) >= 2 * Math.PI) {
      throw new SheetDiagnosis("sheet.stroke-loaded-angle",
        "The loaded angle must overbend the target in its direction and stay short of a full turn", refs);
    }
    if (Math.abs(process.innerRadius - active.radius) > 1e-8) {
      throw new SheetDiagnosis("sheet.stroke-inner-radius",
        "The stroke process releases a different inner radius than the bend", refs);
    }
    if (process.loadedRadius < 0) {
      throw new SheetDiagnosis("sheet.stroke-loaded-radius",
        "The loaded inner radius must not be negative", refs);
    }
    var allowance = bendAllowance(active);
    if (Math.abs(allowance / Math.abs(process.loadedAngle) - (allowance / Math.abs(active.angle) - active.radius)
      - process.loadedRadius) > 1e-8) {
      throw new SheetDiagnosis("sheet.stroke-neutral-length",
        "The loaded radius does not conserve the bend's neutral length", refs);
    }
  }

  /**
   * Evaluate explicit bend angles against physical limits only: finite, short of a full turn and
   * without a negative inner radius. Ranges against authored targets or loaded strokes belong to callers.
   */
  public function evaluate(state:SheetState, root:Int = 0, tolerance:Float = 1e-8):SheetEvaluation {
    if (!Math.isFinite(tolerance) || tolerance <= 0) {
      throw new SheetDiagnosis("sheet.invalid-tolerance",
        "Closure tolerance must be finite and positive");
    }
    if (material.kFactors == null) {
      throw new SheetDiagnosis("sheet.no-k-table",
        "Choose a K table before evaluating a sheet", [material.id]);
    }
    if (wallData.length == 0) throw new SheetDiagnosis("sheet.empty", "A sheet needs a root wall");
    if (root == 0) root = wallData[0].id;
    wall(root);
    for (id in state.ids()) {
      bend(id);
    }
    for (b in bendData) {
      validateBend(b);
      validateMaterial(b);
      var a = state.angle(b.id);
      if (Math.abs(a) >= 2 * Math.PI) {
        throw new SheetDiagnosis("sheet.angle-full-turn", "A bend angle must stay short of a complete turn",
          ["bend:" + b.id]);
      }
      var allowance = bendAllowance(b);
      if (a != 0 && allowance / Math.abs(a) < allowance / Math.abs(b.angle) - b.radius) {
        throw new SheetDiagnosis("sheet.negative-inner-radius",
          "The bend angle would need a negative inner radius for its fixed neutral length", ["bend:" + b.id]);
      }
    }
    var frames:Map<Int, Location> = new Map();
    var tree:Map<Int, Bool> = new Map();
    frames.set(root, placement);
    var queue = [root];
    var cursor = 0;
    while (cursor < queue.length) {
      var id = queue[cursor++];
      var parent = wallFrame(frames, id);
      for (b in bendData) {
        if (isRipped(b.id) || (b.wallA != id && b.wallB != id)) continue;
        var other = b.wallA == id ? b.wallB : b.wallA;
        if (frames.exists(other)) continue;
        var step = relative(b, state.angle(b.id));
        frames.set(other, parent.compose(b.wallA == id ? step : step.inverse()));
        tree.set(b.id, true);
        queue.push(other);
      }
    }
    for (w in wallData) {
      if (!frames.exists(w.id)) {
        throw new SheetDiagnosis("sheet.disconnected",
          "Wall is not connected to the root after rips",
          ["wall:" + w.id]);
      }
    }
    var zones:Map<Int, BendZone> = new Map();
    for (b in bendData) {
      var frameA = wallFrame(frames, b.wallA);
      var actual = wallFrame(frames, b.wallB);
      var expected = frameA.compose(relative(b, state.angle(b.id)));
      if (!isRipped(b.id) && !tree.exists(b.id)) {
        var gap = expected.plane.origin.subtract(actual.plane.origin).length();
        var directionGap = Math.max(expected.plane.xDirection.subtract(actual.plane.xDirection).length(),
          expected.plane.normal.subtract(actual.plane.normal).length());
        if (gap > tolerance || directionGap > tolerance) {
          throw new SheetDiagnosis("sheet.closure-gap",
            "Closure gap " + gap + " mm; frame direction gap " + directionGap,
            ["bend:" + b.id, "wall:" + b.wallA, "wall:" + b.wallB]);
        }
      }
      var local = localZone(b, state.angle(b.id));
      zones.set(b.id,
        new BendZone(b.id,
        frameA.compose(local.frame),
        local.angle,
        local.allowance,
        local.width,
        thickness(),
        local.allowance / Math.abs(b.angle) - b.radius));
    }
    return new SheetEvaluation(frames, zones, wallData, bendData, thickness());
  }
}

/** A zero-gap cut at the child-side seam removes connectivity; the bend strip remains on wall A. */
class Rip {
  public final bend:Int;

  public function new(bend:Int) {
    this.bend = bend;
  }
}

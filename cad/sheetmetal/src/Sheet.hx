package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendSeam.SeamInterval;
import materia.cad.sheetmetal.process.BendProcessResult;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.sheetmetal.BoundaryOrigin;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** One sheet graph owns identities and dimensions; solids and flat patterns are derived from it. */
class Sheet {
  public final placement:Location;
  final wallData:Array<Wall>;
  final bendData:Array<Bend>;
  final ripData:Array<Rip>;

  public function new(public final material:SheetMaterial, ?placement:Location) {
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
    final result = Sheet(material, placement);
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
      throw SheetDiagnosis("sheet.invalid-wall-identity",
        "Wall identity is outside the supported range");
    }
    for (wall in wallData) {
      if (wall.id == id) {
        throw SheetDiagnosis("sheet.duplicate-wall-identity",
          "Wall identity already belongs to this sheet",
          ["wall:" + id]);
      }
    }
    final result = Wall(id, outline);
    wallData.push(result);
    return result;
  }
  public function wall(id:Int):Wall {
    for (w in wallData) {
      if (w.id == id) return w;
    }
    throw SheetDiagnosis("sheet.missing-wall", "Wall does not belong to this sheet", ["wall:" + id]);
  }
  public function bend(id:Int):Bend {
    for (b in bendData) {
      if (b.id == id) return b;
    }
    throw SheetDiagnosis("sheet.missing-bend", "Bend does not belong to this sheet", ["bend:" + id]);
  }
  /** One ledger-owned bend identity, never derived from upstream output count. */
  public function addBend(id:Int,
      wallA:Int, edgeA:WallEdge, wallB:Int, edgeB:WallEdge, angle:Float, radius:Float):Bend {
    validateNewBendIdentity(id);
    return appendConnection(Bend(id,
      {wall: wallA, edge: BendAttachment.fromOutline(wall(wallA).outline, edgeA)},
      {wall: wallB, edge: BendAttachment.fromOutline(wall(wallB).outline, edgeB)},
      angle,
      radius));
  }
  /** Restore nominal seams directly: cuts may have replaced their original contour indexes. */
  public function insertConnection(connection:Bend):Bend {
    if (connection == null) throw SheetDiagnosis("sheet.invalid-bend", "A nominal bend connection is required");
    validateNewBendIdentity(connection.id);
    return appendConnection(connection);
  }
  function validateNewBendIdentity(id:Int):Void {
    if (id <= 0 || id == 2147483647) {
      throw SheetDiagnosis("sheet.invalid-bend-identity",
        "Bend identity is outside the supported range");
    }
    for (bend in bendData) {
      if (bend.id == id) {
        throw SheetDiagnosis("sheet.duplicate-bend-identity",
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
        throw SheetDiagnosis("sheet.bend-edge-in-use",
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
      throw SheetDiagnosis("sheet.bend-edge-mismatch",
        "A bend needs different walls and a nonzero target angle",
        ["bend:" + b.id]);
    }
    wall(b.wallA);
    wall(b.wallB);
    final a = b.edgeA.span;
    final c = b.edgeB.span;
    if (!a.isLine() || !c.isLine()
      || Math.abs(a.length() - c.length()) > 1e-8) {
      throw SheetDiagnosis("sheet.bend-edge-mismatch",
        "Bend edges must be straight and of equal length",
        ["bend:" + b.id]);
    }
  }
  function validateMaterial(b:Bend):Void {
    final a = BendSeam.intervals(wall(b.wallA).outline, b.edgeA.span, true);
    final c = BendSeam.intervals(wall(b.wallB).outline, b.edgeB.span, true);
    var bridge = true;
    var regionA:Array<SeamInterval> = [SeamInterval(0, 1)];
    var regionB:Array<SeamInterval> = [SeamInterval(0, 1)];
    if (b.hasCuts()) {
      bridge = false;
      regionA = [];
      regionB = [];
      final allowance = bendAllowance(b);
      final width = b.edgeA.span.length();
      final seamA = Segment.line(Vec2(0, 0), Vec2(0, width));
      final seamB = Segment.line(Vec2(allowance, width), Vec2(allowance, 0));
      for (region in b.materialRegions(allowance)) {
        final partA = BendSeam.intervals(region, seamA, false);
        final partB = BendSeam.intervals(region, seamB, false);
        if (partA.length == 0
          && (isRipped(b.id) || partB.length == 0)) {
          throw SheetDiagnosis("sheet.cut-isolated-bend-patch",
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
      throw SheetDiagnosis("sheet.cut-seam-disconnected",
        "Bend material has no connection at its nominal seam",
        ["bend:" + b.id]);
    }
    if (!isRipped(b.id) && !bridge) {
      throw SheetDiagnosis("sheet.cut-bend-disconnected",
        "Cut removes every material bridge across an active bend",
        ["bend:" + b.id]);
    }
    if (!BendSeam.matches(a, regionA)
      || (!isRipped(b.id) && !BendSeam.matches(c, regionB))) {
      throw SheetDiagnosis("sheet.cut-seam-mismatch",
        "Wall and bend material intervals differ at their shared seam",
        ["bend:" + b.id]);
    }
  }
  public function updateWall(id:Int, outline:WallOutline):Wall {
    final previous = wall(id);
    final result = Wall(id, outline);
    final index = wallData.indexOf(previous);
    wallData[index] = result;
    final previousBends = bendData.copy();
    try {
      for (i in 0...bendData.length) {
        final b = bendData[i];
        if (b.wallA != id && b.wallB != id) continue;
        final a = b.wallA == id ? remappedEdge(previous.outline, outline, b.edgeA, b.id) : b.edgeA;
        final c = b.wallB == id ? remappedEdge(previous.outline, outline, b.edgeB, b.id) : b.edgeB;
        final replacement = Bend(b.id, {wall: b.wallA, edge: a}, {wall: b.wallB, edge: c}, b.angle, b.radius,
          b.cutTools());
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
    final before = previous.identities();
    var intact = false;
    for (i in 0...before.length) {
      for (j in 0...before[i].length) {
        if (before[i][j] == attachment.identity) {
          final segment = previous.segment(i, j);
          intact = segment.isLine()
            && segment.start.distanceTo(attachment.span.start) < 1e-8
            && segment.end.distanceTo(attachment.span.end) < 1e-8;
        }
      }
    }
    // An interrupted seam is a nominal datum; a material-contour edit cannot redefine it.
    if (!intact) return attachment;
    final identities = next.identities();
    for (i in 0...identities.length) {
      for (j in 0...identities[i].length) {
        if (identities[i][j]
          == attachment.identity) {
          return BendAttachment(attachment.identity,
            next.segment(i, j));
        }
      }
    }
    throw SheetDiagnosis("sheet.bend-edge-removed",
      "Wall edit removed an edge belonging to a bend",
      ["bend:" + bend, attachment.identity]);
  }
  /** Change only material contours; attachment datums remain owned by their bends. */
  public function updateWallMaterial(id:Int, outline:WallOutline):Wall {
    final previous = wall(id);
    final result = Wall(id, outline);
    wallData[wallData.indexOf(previous)] = result;
    return result;
  }
  public function updateBend(id:Int, angle:Float, radius:Float):Bend {
    final previous = bend(id);
    final result = Bend(id,
      {wall: previous.wallA, edge: previous.edgeA},
      {wall: previous.wallB, edge: previous.edgeB},
      angle,
      radius,
      previous.cutTools());
    validateBend(result);
    bendData[bendData.indexOf(previous)] = result;
    return result;
  }
  /** Add an exact developed-region cut; the strip's nominal seam datums remain fixed. */
  public function cutBend(id:Int, region:WallOutline, owner:String, ?origin:BoundaryOrigin):Bend {
    final previous = bend(id);
    final cuts = previous.cutTools().concat([BendCut(region, owner, origin)]);
    final result = Bend(id,
      {wall: previous.wallA, edge: previous.edgeA},
      {wall: previous.wallB, edge: previous.edgeB},
      previous.angle,
      previous.radius,
      cuts);
    bendData[bendData.indexOf(previous)] = result;
    return result;
  }
  public function rip(id:Int):Rip {
    final b = bend(id);
    if (isRipped(b.id)) throw SheetDiagnosis("sheet.already-ripped", "Bend is already cut", ["bend:" + id]);
    final result = Rip(id);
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
    final current = bend(b.id);
    return BendDimensions.allowance(material, current.radius, current.angle);
  }
  public function flat():SheetState {
    final result = SheetState();
    for (b in bendData) result.set(b.id, 0);
    return result;
  }
  public function folded():SheetState {
    final result = SheetState();
    for (b in bendData) result.set(b.id, b.angle);
    return result;
  }

  /** Outward X, edge tangent Y, side-A normal Z. Child attachment uses the opposite tangent. */
  public static function edgeFrame(s:Segment, child:Bool = false):Location {
    if (!s.isLine()) throw SheetDiagnosis("sheet.bend-edge-mismatch", "An arc cannot be a bend edge");
    final tangent = Vector(s.end.x - s.start.x, s.end.y - s.start.y, 0).normalized();
    final p = child ? s.end : s.start;
    final outward = tangent.cross(Vector.Z());
    return Location(Plane(Vector(p.x, p.y, 0), child ? outward.scale(-1) : outward, Vector.Z()));
  }
  function localZone(b:Bend, angle:Float):BendZone {
    final allowance = bendAllowance(b);
    final neutralOffset = allowance / Math.abs(b.angle) - b.radius;
    final edge = b.edgeA.span;
    return BendZone(b.id, edgeFrame(edge), angle, allowance, edge.length(), thickness(), neutralOffset);
  }
  function relative(b:Bend, angle:Float):Location {
    return localZone(b, angle).endFrame().compose(edgeFrame(b.edgeB.span, true).inverse());
  }
  static function wallFrame(frames:Map<Int, Location>, id:Int):Location {
    final result = frames.get(id);
    if (result == null) throw SheetDiagnosis("sheet.missing-wall", "Wall has no evaluated frame", ["wall:" + id]);
    return result;
  }

  /** Refuse a process result that would not load this bend while conserving its authored blank. */
  public function checkStroke(bendId:Int, process:BendProcessResult):Void {
    final active = bend(bendId);
    final refs = ["bend:" + bendId];
    if (isRipped(bendId)) {
      throw SheetDiagnosis("sheet.ripped-stroke",
        "A ripped bend cannot carry a manufacturing stroke", refs);
    }
    if (!Math.isFinite(process.targetAngle) || !Math.isFinite(process.loadedAngle)
      || !Math.isFinite(process.innerRadius) || !Math.isFinite(process.loadedRadius)) {
      throw SheetDiagnosis("sheet.stroke-nonfinite", "Stroke process angles and radii must be finite", refs);
    }
    if (Math.abs(process.targetAngle - active.angle) > 1e-8) {
      throw SheetDiagnosis("sheet.stroke-target",
        "The stroke process targets a different angle than the bend", refs);
    }
    if (process.loadedAngle * active.angle <= 0 || Math.abs(process.loadedAngle) < Math.abs(active.angle)
      || Math.abs(process.loadedAngle) >= 2 * Math.PI) {
      throw SheetDiagnosis("sheet.stroke-loaded-angle",
        "The loaded angle must overbend the target in its direction and stay short of a full turn", refs);
    }
    if (Math.abs(process.innerRadius - active.radius) > 1e-8) {
      throw SheetDiagnosis("sheet.stroke-inner-radius",
        "The stroke process releases a different inner radius than the bend", refs);
    }
    if (process.loadedRadius < 0) {
      throw SheetDiagnosis("sheet.stroke-loaded-radius",
        "The loaded inner radius must not be negative", refs);
    }
    final allowance = bendAllowance(active);
    if (Math.abs(allowance / Math.abs(process.loadedAngle) - (allowance / Math.abs(active.angle) - active.radius)
      - process.loadedRadius) > 1e-8) {
      throw SheetDiagnosis("sheet.stroke-neutral-length",
        "The loaded radius does not conserve the bend's neutral length", refs);
    }
  }

  /**
   * Evaluate explicit bend angles against physical limits only: finite, short of a full turn and
   * without a negative inner radius. Ranges against authored targets or loaded strokes belong to callers.
   */
  public function evaluate(state:SheetState, root:Int = 0, tolerance:Float = 1e-8):SheetEvaluation {
    if (!Math.isFinite(tolerance) || tolerance <= 0) {
      throw SheetDiagnosis("sheet.invalid-tolerance",
        "Closure tolerance must be finite and positive");
    }
    if (material.kFactors == null) {
      throw SheetDiagnosis("sheet.no-k-table",
        "Choose a K table before evaluating a sheet", [material.id]);
    }
    if (wallData.length == 0) throw SheetDiagnosis("sheet.empty", "A sheet needs a root wall");
    if (root == 0) root = wallData[0].id;
    wall(root);
    for (id in state.ids()) {
      bend(id);
    }
    for (b in bendData) {
      validateBend(b);
      validateMaterial(b);
      final a = state.angle(b.id);
      if (Math.abs(a) >= 2 * Math.PI) {
        throw SheetDiagnosis("sheet.angle-full-turn", "A bend angle must stay short of a complete turn",
          ["bend:" + b.id]);
      }
      final allowance = bendAllowance(b);
      if (a != 0 && allowance / Math.abs(a) < allowance / Math.abs(b.angle) - b.radius) {
        throw SheetDiagnosis("sheet.negative-inner-radius",
          "The bend angle would need a negative inner radius for its fixed neutral length", ["bend:" + b.id]);
      }
    }
    final frames:Map<Int, Location> = Map();
    final tree:Map<Int, Bool> = Map();
    frames.set(root, placement);
    final queue = [root];
    var cursor = 0;
    while (cursor < queue.length) {
      final id = queue[cursor++];
      final parent = wallFrame(frames, id);
      for (b in bendData) {
        if (isRipped(b.id) || (b.wallA != id && b.wallB != id)) continue;
        final other = b.wallA == id ? b.wallB : b.wallA;
        if (frames.exists(other)) continue;
        final step = relative(b, state.angle(b.id));
        frames.set(other, parent.compose(b.wallA == id ? step : step.inverse()));
        tree.set(b.id, true);
        queue.push(other);
      }
    }
    for (w in wallData) {
      if (!frames.exists(w.id)) {
        throw SheetDiagnosis("sheet.disconnected",
          "Wall is not connected to the root after rips",
          ["wall:" + w.id]);
      }
    }
    final zones:Map<Int, BendZone> = Map();
    for (b in bendData) {
      final frameA = wallFrame(frames, b.wallA);
      final actual = wallFrame(frames, b.wallB);
      final expected = frameA.compose(relative(b, state.angle(b.id)));
      if (!isRipped(b.id) && !tree.exists(b.id)) {
        final gap = expected.plane.origin.subtract(actual.plane.origin).length();
        final directionGap = Math.max(expected.plane.xDirection.subtract(actual.plane.xDirection).length(),
          expected.plane.normal.subtract(actual.plane.normal).length());
        if (gap > tolerance || directionGap > tolerance) {
          throw SheetDiagnosis("sheet.closure-gap",
            "Closure gap " + gap + " mm; frame direction gap " + directionGap,
            ["bend:" + b.id, "wall:" + b.wallA, "wall:" + b.wallB]);
        }
      }
      final local = localZone(b, state.angle(b.id));
      zones.set(b.id,
        BendZone(b.id,
        frameA.compose(local.frame),
        local.angle,
        local.allowance,
        local.width,
        thickness(),
        local.allowance / Math.abs(b.angle) - b.radius));
    }
    return SheetEvaluation(frames, zones, wallData, bendData, thickness());
  }
}

/** A zero-gap cut at the child-side seam removes connectivity; the bend strip remains on wall A. */
class Rip {

  public function new(public final bend:Int) {}
}

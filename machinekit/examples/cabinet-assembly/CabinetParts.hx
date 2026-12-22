import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;
import machinekit.component.DrilledCollision;
import machinekit.component.DrilledCollision.CollisionBore;
import machinekit.component.CollisionHullFacet;

/** Concept dimensions, not a vendor cabinet or an electrical equipment specification. */
class CabinetParts extends MachineComponent {
  public final kind:String;
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final holes:Array<{x:Float, y:Float}>;
  public final bores:Array<CollisionBore>;

  public function new(kind:String, designation:String, width:Float, depth:Float, height:Float,
      ?holes:Array<{x:Float, y:Float}>, ?additionalBores:Array<CollisionBore>) {
    super(designation, designation, kind == "module" ? "plastic" : (kind == "enclosure" || kind == "cover")
      ? "painted steel" : "aluminium 6061", true);
    this.kind = kind;
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.holes = holes == null ? [] : [for (hole in holes) {x: hole.x, y: hole.y}];
    bores = [for (hole in this.holes) {x: hole.x, y: hole.y, radius: 1.7}];
    if (additionalBores != null) for (bore in additionalBores) bores.push({x: bore.x, y: bore.y, radius: bore.radius});
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("grasp", Face, AssemblyFrames.axial(0, 0, height));
    for (i in 0...this.holes.length) {
      var hole = this.holes[i];
      addConnector('screw${i + 1}', Face, AssemblyFrames.axial(hole.x, hole.y, kind == "module" ? 3 : height));
    }
    addFacet(new CollisionHullFacet(collisionSolids()));
  }

  /** Authored solids retain the same flange, bores and cavity as the visible CAD. */
  function collisionSolids():Array<Array<Float>> {
    if (kind == "spacer") return DrilledCollision.tube(width / 2, 1.25, 0, height);
    if (kind == "enclosure") return CollisionHullFacet.fromBoxes([
      [-width / 2, -depth / 2, 0, width / 2, depth / 2, 2],
      [-width / 2, -depth / 2, 2, -width / 2 + 2, depth / 2, height],
      [width / 2 - 2, -depth / 2, 2, width / 2, depth / 2, height],
      [-width / 2 + 2, -depth / 2, 2, width / 2 - 2, -depth / 2 + 2, height],
      [-width / 2 + 2, depth / 2 - 2, 2, width / 2 - 2, depth / 2, height]
    ]).hulls;
    var pieces = DrilledCollision.plate(width, depth, 0, kind == "module" ? 3 : height, bores);
    if (kind == "module") for (hull in CollisionHullFacet.fromBoxes([
      [-(width - 22) / 2, -(depth - 8) / 2, 3, (width - 22) / 2, (depth - 8) / 2, height]
    ]).hulls) pieces.push(hull);
    return pieces;
  }

  public function target(name:String, x:Float, y:Float, z:Float):Void
    addConnector(name, Mount, AssemblyFrames.axial(x, y, z));

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (kind == "spacer") return Solids.named(Solids.cut(Part.cylinderSpan(width / 2, 0, height),
      [Part.cylinderSpan(1.25, -1, height + 1)]), "spacer");
    var body = Part.box(width, depth, height);
    if (kind == "enclosure") body = Solids.cut(body,
      [Part.box(width - 4, depth - 4, height).translated(new Vector(0, 0, 2))]);
    if (kind == "module") {
      body.close();
      body = Solids.union([
        Part.box(width, depth, 3),
        Part.box(width - 22, depth - 8, height - 3).translated(new Vector(0, 0, 3))
      ]);
    }
    if (detail == Preview && bores.length > 0) body = Solids.cut(body,
      [for (hole in bores) Part.cylinderSpan(hole.radius, -1, height + 1, hole.x, hole.y)]);
    return Solids.named(body, kind);
  }
}

/** A rigid route envelope only: no cable deformation, electrical conductors, or latch physics. */
class CabinetHarness extends MachineComponent {
  /** Nominal round cable envelope; the preview uses bounding prisms. */
  public final radiusMm = 1.5;
  public final points:Array<{x:Float, y:Float, z:Float}>;
  public function new(id:String, points:Array<{x:Float, y:Float, z:Float}>) {
    super("CUSTOM-HARNESS-" + id.toUpperCase(), "Pre-made harness " + id, "plastic", true);
    if (points == null || points.length < 2) throw "Harness needs a route with two endpoints";
    this.points = [for (point in points) {x: point.x, y: point.y, z: point.z}];
    var boxes:Array<Array<Float>> = [];
    for (i in 1...points.length) {
      var a = points[i - 1], b = points[i];
      for (value in [a.x, a.y, a.z, b.x, b.y, b.z]) if (!Math.isFinite(value)) throw "Harness route must be finite";
      var axes = 0;
      for (distance in [b.x - a.x, b.y - a.y, b.z - a.z]) if (Math.abs(distance) > 1e-9) axes++;
      if (axes > 1) throw "Reference harness envelopes need orthogonal route segments";
      boxes.push([
        Math.min(a.x, b.x) - 1.5,
        Math.min(a.y, b.y) - 1.5,
        Math.min(a.z, b.z) - 1.5,
        Math.max(a.x, b.x) + 1.5,
        Math.max(a.y, b.y) + 1.5,
        Math.max(a.z, b.z) + 1.5
      ]);
    }
    addFacet(CollisionHullFacet.fromBoxes(boxes));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("grasp", Face, AssemblyFrames.axial(points[0].x, points[0].y, points[0].z));
    for (i in [0, points.length - 1]) {
      var p = points[i];
      addConnector(i == 0 ? "from" : "to", Face, AssemblyFrames.axial(p.x, p.y, p.z));
    }
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part {
    var parts:Array<Part> = [];
    for (i in 1...points.length) {
      var a = points[i - 1], b = points[i];
      parts.push(Part.box(Math.abs(b.x - a.x) + 3, Math.abs(b.y - a.y) + 3, Math.abs(b.z - a.z) + 3)
        .translated(new Vector((a.x + b.x) / 2, (a.y + b.y) / 2, Math.min(a.z, b.z) - 1.5)));
    }
    return Solids.named(Solids.union(parts), "route-envelope");
  }
}

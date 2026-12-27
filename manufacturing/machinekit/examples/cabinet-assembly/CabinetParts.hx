import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentDetail;
import machinekit.component.DrilledCollision;
import machinekit.component.DrilledCollision.CollisionBore;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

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
    bores = [for (hole in this.holes) new CollisionBore(hole.x, hole.y, 1.7)];
    if (additionalBores != null) {
      for (bore in additionalBores) bores.push(bore);
    }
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
    if (kind == "enclosure") {
      return CollisionHullFacet.fromBoxes([
        [-width / 2, -depth / 2, 0, width / 2, depth / 2, 2],
        [-width / 2, -depth / 2, 2, -width / 2 + 2, depth / 2, height],
        [width / 2 - 2, -depth / 2, 2, width / 2, depth / 2, height],
        [-width / 2 + 2, -depth / 2, 2, width / 2 - 2, -depth / 2 + 2, height],
        [-width / 2 + 2, depth / 2 - 2, 2, width / 2 - 2, depth / 2, height]
      ]).hulls;
    }
    var pieces = DrilledCollision.plate(width, depth, 0, kind == "module" ? 3 : height, bores);
    if (kind == "module") {
      for (hull in CollisionHullFacet.fromBoxes([
        [-(width - 22) / 2, -(depth - 8) / 2, 3, (width - 22) / 2, (depth - 8) / 2, height]
      ]).hulls) {
        pieces.push(hull);
      }
    }
    return pieces;
  }

  public function target(name:String, x:Float, y:Float, z:Float):Void
    addConnector(name, Mount, AssemblyFrames.axial(x, y, z));

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (kind == "spacer") {
      return b.label(b.cutAll(b.label(b.cylinderZ(width / 2, 0, height), "Post"),
        [b.cylinderZ(1.25, -1, height + 1)], ["Bore"]), "Spacer");
    }
    /** A block centred on the part, `inset` in from each side in x and y. */
    function block(insetX:Float, insetY:Float, z0:Float, z1:Float, label:String):Feature
      return b.label(b.boxBetween(insetX - width / 2, width / 2 - insetX, insetY - depth / 2, depth / 2 - insetY, z0,
        z1), label);
    var body:Feature = switch kind {
      case "enclosure": b.label(b.cutAll(block(0, 0, 0, height, "Outside"), [block(2, 2, 2, height + 2, "Inside")]),
        "Enclosure");
      case "module": b.label(b.unionAll([block(0, 0, 0, 3, "Flange"), block(11, 4, 3, height, "Housing")]), "Module");
      case _: block(0, 0, 0, height, "Plate");
    };
    if (detail == Envelope || bores.length == 0) return body;
    return b.label(b.cutAll(body, [for (k => hole in bores)
      b.label(b.cylinderZ(hole.radius, -1, height + 1, hole.x, hole.y), 'Hole ${k + 1}')]), "Holes");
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
      for (value in [a.x, a.y, a.z, b.x, b.y, b.z]) {
        if (!Math.isFinite(value)) throw "Harness route must be finite";
      }
      var axes = 0;
      for (distance in [b.x - a.x, b.y - a.y, b.z - a.z]) {
        if (Math.abs(distance) > 1e-9) axes++;
      }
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
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var runs:Array<Feature> = [];
    for (i in 1...points.length) {
      var from = points[i - 1], to = points[i];
      runs.push(b.label(b.boxBetween(Math.min(from.x, to.x) - radiusMm, Math.max(from.x, to.x) + radiusMm,
        Math.min(from.y, to.y) - radiusMm, Math.max(from.y, to.y) + radiusMm,
        Math.min(from.z, to.z) - radiusMm, Math.max(from.z, to.z) + radiusMm), 'Run $i'));
    }
    return b.label(b.unionAll(runs), "Route envelope");
  }
}

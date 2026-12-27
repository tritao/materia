package machinekit.structural;

import cadkit.modeling.Curve;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import machinekit.structural.FrameAssembly.SectionBounds;
import machinekit.structural.FrameAssembly.StructuralProfile;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonValue;

private typedef DrawingSectionCircle = {x:Float, y:Float, radius:Float};
private typedef DrawingSection = {
  section_id:String,
  dimensions_mm:Array<Float>,
  loops:Array<Array<Array<Float>>>,
  circles:Array<DrawingSectionCircle>,
  area_mm2:Float
};

/** Extrudes an explicit drawing section at any length, retaining line, bulge-arc and circle geometry.
 * Input loops are canonical XY: outer counterclockwise, holes clockwise, no inferred slot dimensions.
 */
class DrawingExtrusionProfile implements StructuralProfile {
  final section:DrawingSection;
  final configurationHash:String;
  public final sectionId:String;
  public function new(section:Any) {
    this.section = validatedSection(materia.project.CanonicalJson.toJsonValue(section));
    this.sectionId = this.section.section_id;
    // Geometry identity excludes supplier, price, download URL and other provenance fields.
    configurationHash = materia.project.CanonicalJson.digest({
      loops: this.section.loops,
      circles: this.section.circles,
      dimensions: this.section.dimensions_mm,
      area: this.section.area_mm2
    });
  }
  /** Declared identity and geometry for portable recipes; excludes supplier metadata. */
  public function sectionText():String {
    var text = materia.project.CanonicalJson.write(section);
    if (text.byteLength() > 4000000) throw "Drawing section payload exceeds portable recipe limit";
    return text;
  }
  public static function fromText(text:String):DrawingExtrusionProfile {
    if (text == null || text.byteLength() > 4000000) throw "Invalid drawing section payload size";
    return new DrawingExtrusionProfile(JsonText.parse(text, "drawing section"));
  }
  public static function defaultSectionText():String return '{"section_id":"REF-S20","dimensions_mm":[20,20],"loops":[[[-10,-10,0],[10,-10,0],[10,10,0],[-10,10,0]]],"circles":[],"area_mm2":400}';

  static function number(raw:JsonValue):Float {
    var value = raw.asNumber();
    if (value == null || !Math.isFinite(value)) throw "Drawing section requires finite numeric coordinates";
    return value;
  }
  static function array(raw:Null<JsonValue>):Array<JsonValue> {
    var items = raw?.asList();
    if (items == null) throw "Drawing section requires arrays";
    return items;
  }
  static function validatedSection(raw:JsonValue):DrawingSection {
    if (raw == Null) throw "Missing drawing section";
    var obj = raw.asObject();
    var id = obj?.string("section_id");
    if (id == null || id.byteLength() > 12
      || machinekit.component.PartNumberLint.problems(id).length != 0) {
      throw "Drawing section requires a lint-valid section_id of at most 12 characters";
    }
    if (obj == null) throw "Missing drawing section";
    var dims = array(obj.field("dimensions_mm"));
    if (dims.length != 2 || number(dims[0]) <= 0 || number(dims[1]) <= 0) throw "Invalid drawing section dimensions";
    var dimensions:Array<Float> = [number(dims[0]), number(dims[1])];
    var rawLoops = array(obj.field("loops")), rawCircles = array(obj.field("circles"));
    if (rawLoops.length == 0
      || rawLoops.length > 1024 || rawCircles.length > 1024) {
      throw "Invalid drawing section contour count";
    }
    var loops:Array<Array<Array<Float>>> = [], circles:Array<DrawingSectionCircle> = [];
    var count = 0;
    for (rawLoop in rawLoops) {
      var vertices = array(rawLoop), loop:Array<Array<Float>> = [];
      count += vertices.length;
      if (vertices.length < 3 || count > 100000) throw "Invalid drawing section vertex count";
      for (rawVertex in vertices) {
        var v = array(rawVertex);
        if (v.length != 3) throw "Drawing vertices require x, y and bulge";
        var x = number(v[0]), y = number(v[1]), bulge = number(v[2]);
        if (Math.abs(x) > dimensions[0] / 2 + 0.02
          || Math.abs(y) > dimensions[1] / 2 + 0.02) {
          throw "Drawing vertex exceeds section bounds";
        }
        loop.push([x, y, bulge]);
      }
      for (i in 0...loop.length) {
        var a = loop[i], b = loop[(i + 1) % loop.length];
        if (Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) < 1e-10) throw "Drawing section has a degenerate edge";
      }
      loops.push(loop);
    }
    for (rawCircle in rawCircles) {
      var c = rawCircle.asObject();
      if (c == null) throw "Invalid drawing section circle";
      var cx = c.field("x"), cy = c.field("y"), cr = c.field("radius");
      if (cx == null || cy == null || cr == null) throw "Invalid drawing section circle";
      var x = number(cx), y = number(cy), radius = number(cr);
      if (radius <= 0 || Math.abs(x) + radius > dimensions[0] / 2 + 0.02
        || Math.abs(y) + radius > dimensions[1] / 2 + 0.02) {
        throw "Invalid drawing section circle";
      }
      circles.push({x: x, y: y, radius: radius});
    }
    var areaField = obj.field("area_mm2");
    if (areaField == null) throw "Invalid drawing section area";
    var area = number(areaField);
    if (area <= 0 || area > dimensions[0] * dimensions[1] + 0.01) throw "Invalid drawing section area";
    return {section_id: id, dimensions_mm: dimensions, loops: loops, circles: circles, area_mm2: area};
  }
  /** Conservative rectangular-envelope torsion constant; measured torsion requires solving Saint-Venant's problem. */
  public function torsionConstant():Float {
    var dimensions = section.dimensions_mm;
    var a = Math.max(dimensions[0], dimensions[1]), b = Math.min(dimensions[0], dimensions[1]);
    return a * b * b * b * (1.0 / 3 - 0.21 * b / a * (1 - b * b * b * b / (12 * a * a * a * a)));
  }

  public function profileDesignation():String return "DRAWING-" + sectionId;
  /** Canonical geometry participates in revision keys, independently of the declared identity. */
  public function geometryIdentity():String return configurationHash;
  public function profileDescription():String return "Drawing-derived extrusion; interfaces unqualified";
  public function sectionBounds():SectionBounds {
    var dimensions = section.dimensions_mm;
    return {minX: -dimensions[0] / 2, maxX: dimensions[0] / 2, minY: -dimensions[1] / 2, maxY: dimensions[1] / 2};
  }

  /** The closed outline of `vertices`, each edge named by its loop and place (`L0.e3`), so the faces extruded from it are strong. */
  static function loop(vertices:Array<Array<Float>>, index:Int):Curve {
    var edges:Array<Curve> = [];
    defer {
      for (edge in edges) edge.close();
    }
    for (i in 0...vertices.length) {
      var a = vertices[i], b = vertices[(i + 1) % vertices.length];
      var start = new Vector(a[0], a[1]), end = new Vector(b[0], b[1]);
      edges.push(Curve.named(Math.abs(a[2]) < 1e-12 ? Curve.line(start, end) : Curve.arc(start,
        new Vector((a[0] + b[0]) / 2 + (b[1] - a[1]) * a[2] / 2, (a[1] + b[1]) / 2 - (b[0] - a[0]) * a[2] / 2),
        end), 'L$index.e$i'));
    }
    var wire = Curve.wire(edges);
    return wire;
  }

  public function geometry(length:Float):Part {
    if (!Math.isFinite(length) || length <= 0) throw "Drawing extrusion requires a positive length";
    var loops = section.loops, circles = section.circles;
    var wires:Array<Curve> = [];
    try {
      for (k => vertices in loops) wires.push(loop(vertices, k));
      for (k => circle in circles) {
        wires.push(Curve.named(Curve.circle(circle.radius,
          new Plane(new Vector(circle.x, circle.y), Vector.X(), Vector.Z().scale(-1))), 'C$k'));
      }
      var face = Sketch.face(wires[0], wires.slice(1));
      var part:Part;
      {
        defer face.close();
        part = face.extrude(length);
      }
      for (wire in wires) wire.close();
      wires = [];
      var bounds = part.shape.bounds(), dimensions = section.dimensions_mm;
      if (!part.valid() || part.solidCount() != 1 || Math.abs(bounds.get_min().get_x() + dimensions[0] / 2) > 0.02
        || Math.abs(bounds.get_max().get_x() - dimensions[0] / 2) > 0.02
        || Math.abs(bounds.get_min().get_y() + dimensions[1] / 2) > 0.02 || Math.abs(bounds.get_max().get_y()
        - dimensions[1] / 2) > 0.02 || Math.abs(part.volume() / length - section.area_mm2) > Math.max(0.001,
        section.area_mm2 * 0.00001)) {
        part.close();
        throw "Drawing extrusion does not reproduce section area";
      }
      return part;
    } catch (error:Exception) {
      for (wire in wires) wire.close();
      throw error;
    }
  }
}

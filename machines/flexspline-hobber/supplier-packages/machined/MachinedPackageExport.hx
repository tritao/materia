import materia.project.FileAccess;
import hobber.HobberMadePart;
import materia.cad.MeshFeatureEdges;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.ManufacturingRoute.RouteHole;
import materia.machine.motion.BallNut;
import materia.machine.motion.NutBlock;

/** Writes the machined and ground-stock parts of FlexsplineHobber for a machine shop or a ground-stock vendor: one STEP per part in
    its own frame (longest side along X, shortest along Z, minimum corner at the origin, holes cut), and machined-package.json with
    the route, stock, mass, holes (probed in the solid: present, through or blind), a tessellation for the drawings and the STEP
    re-import volume. The installed routed components and their joint machining are the source
    FlexsplineHobber installs. machined_package.py makes the drawings, the tables and the checks.
    Usage: hl main.hl <output dir>. */
class MachinedPackageExport {

  static function r(v:Float, digits:Int = 4):Float {
    final f = Math.pow(10, digits);
    return Math.fround(v * f) / f;
  }

  static function cylinderAlong(position:Array<Float>, direction:Array<Float>, radius:Float, from:Float,
      to:Float):Part return materia.machine.component.PartRecordings
    .evaluate(b -> b.cylinderAlong(Vector(position[0], position[1], position[2]),
    Vector(direction[0], direction[1], direction[2]),
    radius,
    from,
    to));

  /** The probe of a slot: the cylinders at its two ends and the box between them (axis-aligned: the part frame is a permutation of the work frame). */
  static function stadiumAlong(hole:RouteHole, radius:Float, from:Float, to:Float):Part {
    final a = hole.slotAxis;
    if (a == null) throw 'Slot hole ${hole.id} is missing slotAxis';
    final d = hole.direction;
    final half = (hole.slotLength ?? 0.0) / 2;
    final p = hole.position;
    final w = [d[1] * a[2] - d[2] * a[1], d[2] * a[0] - d[0] * a[2], d[0] * a[1] - d[1] * a[0]];
    final lo = [1e9, 1e9, 1e9];
    final hi = [-1e9, -1e9, -1e9];
    for (sa in [-1.0, 1.0]) {
      for (sw in [-1.0, 1.0]) {
        for (sd in [from, to]) {
          for (i in 0...3) {
            final v = p[i] + sd * d[i] + sa * half * a[i] + sw * radius * w[i];
            lo[i] = Math.min(lo[i], v);
            hi[i] = Math.max(hi[i], v);
          }
        }
      }
    }
    final dir = Vector(d[0], d[1], d[2]);
    return materia.machine.component.PartRecordings.evaluate(b -> {
      final parts:Array<materia.cad.parametric.Feature> = [b.boxBetween(lo[0], hi[0], lo[1], hi[1], lo[2], hi[2])];
      for (s in [-1.0, 1.0]) {
        parts.push(b.cylinderAlong(Vector(p[0] + s * half * a[0], p[1] + s * half * a[1], p[2] + s * half * a[2]),
          dir, radius, from, to));
      }
      b.unionAll(parts);
    });
  }

  /** Volume of the solid inside a probe cylinder (a stadium for a slot) along a hole's axis between `from` and `to` (mm from the mouth). */
  static function probe(body:Part, hole:RouteHole, radius:Float, from:Float, to:Float):{inside:Float, whole:Float} {
    final slot = hole.slotLength != null && hole.slotLength > 0;
    final tool = slot
      ? stadiumAlong(hole, radius, from, to) : cylinderAlong(hole.position, hole.direction, radius, from,
      to);
    final common = body.intersect(tool);
    final inside = common.volume(),
      whole = (Math.PI * radius * radius + (slot ? 2 * radius * (hole.slotLength ?? 0.0) : 0)) * (to - from);
    common.close();
    tool.close();
    return {inside: inside, whole: whole};
  }

  static function holeJson(body:Part, hole:RouteHole):Any {
    final depth = hole.depth;
    final r0 = hole.diameter / 2;
    final k = 1.02;
    final slotExtra = hole.slotLength != null && hole.slotLength > 0 ? 2 * r0 * (hole.slotLength ?? 0.0) : 0.0;
    // Empty bore at 0.98 r; the material in a 1.02 r probe is the wall ring, so its volume gives the length of wall the hole runs
    // through: L = V / (pi r^2 (k^2 - 1)). A hole that is missing gives 25 times that, a wider one gives none.
    final inner = probe(body, hole, r0 * 0.98, 0.05, depth - 0.05);
    final outer = probe(body, hole, r0 * k, 0, depth);
    final emptyBore = inner.inside < 0.005 * inner.whole;
    // A slot's ring area is that of the offset stadium: pi r^2 (k^2 - 1) + 2 r L (k - 1).
    final wall = outer.inside / (Math.PI * r0 * r0 * (k * k - 1) + (slotExtra > 0 ? slotExtra * (k - 1) : 0.0));
    final behind = probe(body, hole, r0 * 0.9, depth + 0.1, depth + 0.6);
    final backing = behind.inside / behind.whole;
    final through = backing < 0.5;
    final present = emptyBore && wall > 0.5 && wall <= depth + 0.3 && (through || Math.abs(wall - depth) < 0.3);
    return {
      id: hole.id,
      kind: hole.kind,
      thread: hole.thread,
      diameter: r(hole.diameter),
      nominal: r(hole.nominal),
      fit: hole.fit,
      depth: r(hole.depth),
      position: [for (v in hole.position) r(v)],
      direction: [for (v in hole.direction) r(v, 6)],
      slotLength: hole.slotLength == null ? 0 : r(hole.slotLength),
      slotAxis: hole.slotAxis == null ? null : [for (v in hole.slotAxis) r(v, 6)],
      present: present,
      emptyBore: emptyBore,
      wallLength: r(wall, 3),
      backing: r(backing),
      through: through,
      cutDepth: r(Math.min(wall, depth), 3)
    };
  }

  static function stockJson(route:ManufacturingRoute):Null<Any> {
    final s = route.stock;
    if (s == null) return null;
    return {
      id: s.id, kind: s.kind, material: s.material, thickness: s.thickness, thicknessTolerance: s.thicknessTolerance,
      flatness: s.flatness, parallelism: s.parallelism, roughnessRa: s.roughnessRa, source: s.source, assumed: s.assumed
    };
  }

  static function routeJson(route:ManufacturingRoute):Any return {
    kind: '${route.kind}',
    process: route.process(),
    supplier: route.supplier(),
    setups: route.setups,
    toleranceClass: route.toleranceClass,
    stock: stockJson(route),
    sheet: route.sheet,
    bar: route.bar,
    faces: [for (f in route.machinedFaces()) {name: f.name, tolerance: f.tolerance, roughnessRa: f.roughnessRa}]
  };

  static function floats(bytes:std.bytes.Bytes, count:Int,
      digits:Int):Array<Float> return [for (i in 0...count) r(bytes.getDouble(i * 8), digits)];

  /** One part: STEP, JSON entry. `holes` are in the authored frame; both are moved into the part's drawing frame. */
  static function exportPart(dir:String, component:MachineComponent, holes:Array<RouteHole>, quantity:Int,
      title:String):Any {
    final route = ManufacturingRoute.of(component);
    if (route == null) throw 'No manufacturing route on ${component.designation}';
    final authored = component.geometry();
    final box = PosedParts.boxOf(authored);
    final lo = [box.minX, box.minY, box.minZ];
    final hi = [box.maxX, box.maxY, box.maxZ];
    final dims = [for (i in 0...3) hi[i] - lo[i]];
    // Old axis o0 (longest) becomes X, o1 Y, o2 Z; an odd permutation flips Z so the move stays a rotation.
    final order = [0, 1, 2];
    order.sort((a, b) -> if (dims[a] > dims[b] + 1e-9) -1 else if (dims[b] > dims[a] + 1e-9) 1 else a - b);
    final images:Array<Array<Float>> = [[0, 0, 0], [0, 0, 0], [0, 0, 0]];
    images[order[0]][0] = 1;
    images[order[1]][1] = 1;
    var inversions = 0;
    for (i in 0...3) {
      for (j in i + 1...3) {
        if (order[i] > order[j]) inversions++;
      }
    }
    images[order[2]][2] = inversions % 2 == 0 ? 1 : -1;
    function image(p:Array<Float>):Array<Float> return [for (k in 0...3) p[0] * images[0][k] + p[1] * images[1][k]
      + p[2] * images[2][k]];
    final rotated =
      authored.placed(Location(Plane(Vector(0, 0, 0), Vector(images[0][0], images[0][1], images[0][2]),
      Vector(images[2][0], images[2][1], images[2][2]))));
    authored.close();
    final rb = PosedParts.boxOf(rotated);
    final shift = [-rb.minX, -rb.minY, -rb.minZ];
    final part = rotated.translated(Vector(shift[0], shift[1], shift[2]));
    rotated.close();
    function local(p:Array<Float>):Array<Float> {
      final q = image(p);
      return [q[0] + shift[0], q[1] + shift[1], q[2] + shift[2]];
    }
    function turn(v:Array<Float>):Array<Float> return image(v);
    final size = PosedParts.boxOf(part);
    final moved:Array<RouteHole> = [for (h in holes) {
      id: h.id, kind: h.kind, thread: h.thread, diameter: h.diameter, nominal: h.nominal, fit: h.fit, depth: h.depth,
      position: local(h.position), direction: turn(h.direction), slotLength: h.slotLength,
      slotAxis: h.slotAxis == null ? null : turn(h.slotAxis)
    }];
    final id = component.designation;
    final volume = part.volume();
    final physical = materia.material.MaterialLibrary.require(component.materialId).physical;
    final mass = volume * 1e-9 * physical.density;
    final stepPath = '$dir/$id.step';
    part.shape.exportStep(stepPath);
    final back = materia.cad.Shape.importStep(stepPath);
    final stepVolume = back.volume();
    back.close();
    final holeData = [for (h in moved) holeJson(part, h)];
    final mesh = part.shape.tessellate(0.05, 0.3);
    final vertexCount = mesh.vertexCount;
    final indexCount = mesh.indexCount;
    final vertices = [for (i in 0...vertexCount * 3) r(mesh.vertices.getDouble(i * 8), 3)];
    final triangles = [for (i in 0...indexCount) mesh.indices.getInt32(i * 4)];
    final flags = MeshFeatureEdges.ofMesh(mesh);
    final edges:Array<Float> = [];
    for (i in 0...flags.length) {
      if (flags[i]) {
        for (k in 0...6) {
          edges.push(r(mesh.edgeSegments.getDouble(i * 48 + k * 8),
            3));
        }
      }
    }
    part.close();
    return {
      id: id,
      title: title,
      partNumber: component.bom.partNumber,
      description: component.description,
      step: '$id.step',
      quantity: quantity,
      material: component.materialSpec(),
      density: physical.density,
      volume: volume,
      stepVolume: stepVolume,
      mass: mass,
      size: [r(size.maxX - size.minX), r(size.maxY - size.minY), r(size.maxZ - size.minZ)],
      authoredSize: dims,
      frame: {
        images: images,
        shift: shift,
        note: "own frame = image(authored) + shift; images[i] is where authored axis i goes"
      },
      route: routeJson(route),
      holes: holeData,
      mesh: {vertices: vertices, triangles: triangles, edges: edges}
    };
  }

  static function main() run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length != 1) throw "usage: hl main.hl <output dir>";
    final dir = args[0];
    FileAccess.createDirectory(dir);
    FileAccess.createDirectory(dir + "/step");
    final parts:Array<Any> = [];
    // The parts of the built machine: the holes its bolted joints derive (BOM_PLAN F1) are cut into them.
    final machine = FlexsplineHobber();
    HobberAssemblyTooling.writeCsv(dir + "/assembly-tooling.csv", machine);
    // The installed assembly is the inventory. A new routed member cannot be
    // forgotten by a second hand-maintained design list. BOM revision checking
    // also prevents two different finished parts sharing one drawing number.
    machine.billOfMaterials();
    final grouped = Map<String, {component:MachineComponent, quantity:Int, instance:String}>();
    final order:Array<String>= [];
    for (entry in machine.components()) {
      if (ManufacturingRoute.of(entry.component) != null) {
        final key = entry.component.bom.partNumber;
        final existing = grouped.get(key);
        if (existing == null) {
          grouped.set(key, {component: entry.component, quantity: 1, instance: entry.id});
          order.push(key);
        } else {
          existing.quantity++;
        }
      }
    }
    for (key in order) {
      final item = grouped.get(key);
      if (item == null) throw "Missing routed part: " + key;
      final part = item.component;
      var holes = part.derivedRouteHoles();
      if (part is HobberMadePart) holes = part.holes();
      else if (part is NutBlock) holes = part.holes();
      else if (part is hobber.HobberChipCover) holes = holes.concat(part.toolHoles());
      else if ((part is materia.machine.motion.ScrewLinearModulePart)) {
        final modulePart = part;
        final s = modulePart.spec;
        if (modulePart.role == "nutCarrier") {
          final diameter = BallNut().screwDiameter + 2 * (materia.machine.motion.ScrewLinearModuleSpec.GAP + 0.2);
          holes.push({
            id: "screw-clearance",
            kind: "bore",
            thread: null,
            diameter: diameter,
            nominal: diameter,
            fit: null,
            depth: s.carrierThickness,
            position: [s.centre - s.carrierThickness / 2, 0.0, s.axisHeight()],
            direction: [1.0, 0, 0]
          });
        }
      }
      if (part == machine.spindle.arbor) {
        holes.push({
          id: "pull-stud-thread",
          kind: "tapped",
          thread: "M12",
          diameter: 12.0,
          nominal: 12.0,
          fit: null,
          depth: 20.0,
          position: [0.0, 0, -48.4],
          direction: [0.0, 0, 1]
        });
      }
      if (item.instance == "outboardGland") {
        for (x in [-16.0, 16.0]) {
          holes.push({
            id: x < 0 ? "spanner1" : "spanner2",
            kind: "bore",
            thread: null,
            diameter: 2.0,
            nominal: 2.0,
            fit: null,
            depth: 2.0,
            position: [x, 0, 27],
            direction: [0.0, 0, -1]
          });
        }
      }
      parts.push(exportPart(dir + "/step", part, holes, item.quantity, part.description));
      println("exported " + part.designation + " x" + item.quantity);
    }
    final data = {
      machine: "FlexsplineHobber",
      generated: "machined-package export",
      barWidths: materia.machine.structural.GroundStock.barWidths(),
      limits: {maxSetups: ManufacturingRoute.MAX_SETUPS, maxExtent: ManufacturingRoute.MAX_EXTENT},
      parts: parts
    };
    FileAccess.writeText('$dir/machined-package.json', materia.project.CanonicalJson.write(data));
    println('wrote $dir/machined-package.json with ${parts.length} parts');
  }
}

import CadKit;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;

private typedef ExcavatorHole = {
  var x:Float;
  var z:Float;
  var radius:Float;
}

/** One separately generated B-rep component in the excavator example. */
class ExcavatorComponent {

  public function new(public final name:String, public final part:Part) {}

  public function close():Void part.close();
}

/**
  Code-authored, multi-part excavator geometry for the assembly workflow.
  All dimensions are millimetres. The example deliberately builds independent
  OCCT solids rather than importing a mesh or collapsing the mechanism into one
  shape. The parts use a provisional shared mechanism coordinate space; an
  assembly document will own explicit placements and joints in a later stage.
 **/
class ProceduralExcavator {
  static final SIDE_PLANE_NORMAL:Vector = Vector.Y().scale(-1);

  public static function build(?progress:(String) -> Void):Array<ExcavatorComponent> {
    final report = progress ?? ((message:String) -> {});
    final result:Array<ExcavatorComponent> = [];
    try {
      report("Building Base");
      result.push(ExcavatorComponent("Base", buildBase()));
      report("Built Base");
      report("Building BasePin");
      result.push(ExcavatorComponent("BasePin", buildBasePin()));
      report("Built BasePin");
      report("Building Boom");
      result.push(ExcavatorComponent("Boom", buildBoom()));
      report("Built Boom");
      report("Building Stick");
      result.push(ExcavatorComponent("Stick", buildStick()));
      report("Built Stick");
      report("Building Bucket");
      result.push(ExcavatorComponent("Bucket", buildBucket()));
      report("Built Bucket");
      report("Building BucketLink1");
      result.push(ExcavatorComponent("BucketLink1", buildBucketLink(true)));
      report("Built BucketLink1");
      report("Building BucketLink2");
      result.push(ExcavatorComponent("BucketLink2", buildBucketLink(false)));
      report("Built BucketLink2");
      report("Building hydraulic cylinders");
      result.push(ExcavatorComponent("BoomCylinderOuter",
        buildCylinderOuter(Vector(-14, 0, 53),
        extendLine(Vector(-14, 0, 53), Vector(11, 0, 128), 2.15),
        10.1,
        6.2,
        30)));
      result.push(ExcavatorComponent("BoomCylinderInner",
        buildCylinderInner(Vector(11, 0, 128), Vector(77, 0, 295), 6.0, 8.5, 15)));
      result.push(ExcavatorComponent("StickCylinderOuter",
        buildCylinderOuter(Vector(39, 0, 174), Vector(209, 0, 134), 9.8, 5.8, 30)));
      result.push(ExcavatorComponent("StickCylinderInner",
        buildCylinderInner(Vector(84, 0, 132), Vector(257, 0, 92), 6.1, 7.5, 15)));
      result.push(ExcavatorComponent("BucketCylinderOuter",
        buildCylinderOuter(Vector(87, 0, 150), Vector(245, 0, 83), 6.2, 3.6, 15)));
      result.push(ExcavatorComponent("BucketCylinderInner",
        buildCylinderInner(Vector(128, 0, 119), Vector(291, 0, 52), 3.8, 6.0, 15)));
      report("Built hydraulic cylinders");
      if (result.length != 13) throw "procedural excavator component inventory must contain 13 occurrences";
      return result;
    } catch (error:Exception) {
      for (component in result) component.close();
      throw error;
    }
  }

  static function buildBase():Part {
    final scope = Scope();
    defer scope.close();
    final pieces:Array<Part> = [];
    pieces.push(scope.own(boxAt(52, 96, 16, 0, 0, 10)));
    pieces.push(scope.own(boxAt(42, 42, 80, -5, 0, 26)));
    // Track rails and their end drums make the undercarriage read as a
    // tracked vehicle instead of a plain support block.
    for (side in [-1, 1]) {
      final y = side * 54.0;
      pieces.push(scope.own(boxAt(88, 12, 10, 0, y, 0)));
      for (x in [-30.0, 0.0, 30.0]) {
        pieces.push(scope.own(cylinderBetween(Vector(x, y + 6, 8),
          Vector(x, y - 6, 8),
          6.5)));
      }
    }
    final result = fuseAll(scope, pieces);
    scope.release(result);
    return result;
  }

  static function buildBasePin():Part {
    return cylinderBetween(Vector(-1, 50, 85), Vector(-1, -50, 85), 10);
  }

  static function buildBoom():Part {
    final anchorX = -1.0;
    final anchorZ = 85.0;
    final scaleX = 4.28;
    final scaleZ = 1.37;
    final outline = scaleOutline([
      Vector(-30, 65),
      Vector(-18, 61),
      Vector(0, 65),
      Vector(13, 88),
      Vector(25, 112),
      Vector(29, 139),
      Vector(35, 165),
      Vector(46, 181),
      Vector(57, 190),
      Vector(68, 194),
      Vector(72, 203),
      Vector(50, 210),
      Vector(-15, 100)
    ],
      anchorX,
      anchorZ,
      scaleX,
      scaleZ);
    final plate = profilePlate(57, outline, []);
    return addBossPairs(plate,
      [
        {x: anchorX, z: anchorZ, radius: 30.0},
        {x: anchorX + (52 - anchorX) * scaleX, z: anchorZ + (190 - anchorZ) * scaleZ, radius: 30.0}
      ],
      61,
      [
        hole(anchorX, anchorZ, 14),
        hole(anchorX + (52 - anchorX) * scaleX, anchorZ + (190 - anchorZ) * scaleZ, 14),
        hole(anchorX + (21 - anchorX) * scaleX, anchorZ + (119 - anchorZ) * scaleZ, 9),
        hole(anchorX + (5 - anchorX) * scaleX, anchorZ + (85 - anchorZ) * scaleZ, 4.5),
        hole(anchorX + (26 - anchorX) * scaleX, anchorZ + (132 - anchorZ) * scaleZ, 4.5),
        hole(anchorX + (35 - anchorX) * scaleX, anchorZ + (158 - anchorZ) * scaleZ, 4.5),
        hole(anchorX + (43 - anchorX) * scaleX, anchorZ + (171 - anchorZ) * scaleZ, 4.5)
      ]);
  }

  static function buildStick():Part {
    final anchorX = 49.0;
    final anchorZ = 184.0;
    final scaleX = 3.42;
    final scaleZ = 1.41;
    final outline = scaleOutline([
      Vector(42, 185),
      Vector(53, 196),
      Vector(84, 174),
      Vector(139, 137),
      Vector(153, 124),
      Vector(150, 111),
      Vector(136, 120),
      Vector(79, 155),
      Vector(49, 171)
    ],
      anchorX,
      anchorZ,
      scaleX,
      scaleZ);
    final scope = Scope();
    defer scope.close();
    final plate = scope.own(profilePlate(32,
      outline,
      [
        hole(anchorX, anchorZ, 9.75),
        hole(mapProfilePoint(144, 124, anchorX, anchorZ, scaleX, scaleZ).x,
          mapProfilePoint(144, 124, anchorX, anchorZ, scaleX, scaleZ).z,
          9.75),
        hole(mapProfilePoint(85, 157, anchorX, anchorZ, scaleX, scaleZ).x,
          mapProfilePoint(85, 157, anchorX, anchorZ, scaleX, scaleZ).z,
          6.3),
        hole(320, 108, 5),
        hole(290, 116, 4)
      ]));
    final eye = scope.own(pinEye(anchorX, anchorZ, 16.5, 9.75, 32));
    final result = scope.own(plate.combine(eye));
    scope.release(result);
    return result;
  }

  static function buildBucket():Part {
    // Thin cheeks, a cross barrel, faceted shell web, cutting edge, and
    // separated teeth keep the bucket a single detailed solid.
    final anchorX = 137.0;
    final anchorZ = 119.0;
    final outline = scaleOutline([
      Vector(130, 125),
      Vector(145, 117),
      Vector(166, 99),
      Vector(173, 93),
      Vector(178, 81),
      Vector(184, 72),
      Vector(181, 58),
      Vector(169, 68),
      Vector(155, 86),
      Vector(139, 94),
      Vector(126, 106)
    ],
      anchorX,
      anchorZ,
      1.75,
      1.46);
    final scope = Scope();
    defer scope.close();
    final leftCheek = scope.own(profilePlate(2, outline, []));
    final leftPlaced = scope.own(leftCheek.translated(Vector(0, -48, 0)));
    final rightCheek = scope.own(profilePlate(2, outline, []));
    final rightPlaced = scope.own(rightCheek.translated(Vector(0, 48, 0)));
    final pieces:Array<Part> = [leftPlaced, rightPlaced];
    final barrelOuter = scope.own(cylinderBetween(Vector(anchorX, 51.7, anchorZ),
      Vector(anchorX, -51.7, anchorZ),
      9));
    final barrelInner = scope.own(cylinderBetween(Vector(anchorX, 52.7, anchorZ),
      Vector(anchorX, -52.7, anchorZ),
      6));
    pieces.push(scope.own(barrelOuter.subtract(barrelInner)));
    pieces.push(scope.own(boxAt(18, 100, 9, 202, 0, 29)));
    pieces.push(scope.own(boxAt(18, 98, 2, 198, 0, 42)));
    for (y in [-36.0, -18.0, 0.0, 18.0, 36.0]) pieces.push(scope.own(boxAt(13, 10, 22, 211, y, 10)));
    final result = fuseAll(scope, pieces);
    // Re-cut the pivot bores after joining the cheek, barrel, shell, and lip.
    final secondPin = mapProfilePoint(165, 91, anchorX, anchorZ, 1.75, 1.46);
    final boreA = scope.own(cylinderBetween(Vector(anchorX, 51, anchorZ), Vector(anchorX, -51, anchorZ), 6));
    final boreB = scope.own(cylinderBetween(Vector(secondPin.x, 51, secondPin.z),
      Vector(secondPin.x, -51, secondPin.z),
      5.2));
    final cutA = scope.own(result.subtract(boreA));
    final cutB = scope.own(cutA.subtract(boreB));
    final cutC = scope.own(cutB.subtract(scope.own(cylinderBetween(Vector(165, 51, 68),
      Vector(165, -51, 68),
      3.2))));
    final cutD = scope.own(cutC.subtract(scope.own(cylinderBetween(Vector(183, 51, 52),
      Vector(183, -51, 52),
      3.2))));
    final cutE = scope.own(cutD.subtract(scope.own(cylinderBetween(Vector(150, 51, 96),
      Vector(150, -51, 96),
      3.2))));
    scope.release(cutE);
    return cutE;
  }

  static function buildBucketLink(first:Bool):Part {
    final z1 = first ? 112.0 : 105.0;
    final z2 = first ? 151.0 : 158.0;
    final anchorX = 129.5;
    final anchorZ = (z1 + z2) / 2;
    final scaleX = first ? 0.72 : 1.14;
    final scaleZ = first ? 1.1 : 1.03;
    final bossLength = first ? 27.0 : 47.0;
    final bossRadius = first ? 7.4 : 7.8;
    final holeRadius = first ? 4.5 : 4.0;
    final sourceOutline = first ? [
      Vector(111, z1 - 7),
      Vector(121, z1 - 9),
      Vector(143, z2 - 5),
      Vector(148, z2 + 3),
      Vector(139, z2 + 9),
      Vector(116, z1 + 8)
    ] : [
      Vector(111, z1 - 7),
      Vector(121, z1 - 9),
      Vector(130, z1 + 4),
      Vector(138, z2 - 18),
      Vector(143, z2 - 5),
      Vector(148, z2 + 3),
      Vector(143, z2 + 7),
      Vector(139, z2 + 9),
      Vector(116, z1 + 8),
      Vector(112, z1 + 1)
    ];
    final plate = profilePlate(first ? 20 : 5, scaleOutline(sourceOutline, anchorX, anchorZ, scaleX, scaleZ), []);
    return addBossPairs(plate,
      [
        {
          x: mapProfilePoint(116, z1, anchorX, anchorZ, scaleX, scaleZ).x,
          z: mapProfilePoint(116, z1, anchorX, anchorZ, scaleX, scaleZ).z,
          radius: bossRadius
        },
        {
          x: mapProfilePoint(143, z2, anchorX, anchorZ, scaleX, scaleZ).x,
          z: mapProfilePoint(143, z2, anchorX, anchorZ, scaleX, scaleZ).z,
          radius: bossRadius
        }
      ],
      bossLength,
      [
        hole(mapProfilePoint(116, z1, anchorX, anchorZ, scaleX, scaleZ).x,
          mapProfilePoint(116, z1, anchorX, anchorZ, scaleX, scaleZ).z,
          holeRadius),
        hole(mapProfilePoint(143, z2, anchorX, anchorZ, scaleX, scaleZ).x,
          mapProfilePoint(143, z2, anchorX, anchorZ, scaleX, scaleZ).z,
          holeRadius)
      ]);
  }

  static function buildCylinderOuter(start:Vector,
      end:Vector, outerRadius:Float, boreRadius:Float, eyeWidth:Float):Part {
    final scope = Scope();
    defer scope.close();
    final outer = scope.own(cylinderBetween(start, end, outerRadius));
    final inner = scope.own(cylinderBetween(start, end, boreRadius));
    final tube = scope.own(outer.subtract(inner));
    final eye = scope.own(pinEye(start.x, start.z, outerRadius * 1.35, Math.min(boreRadius, 4.5), eyeWidth));
    final withEye = scope.own(tube.combine(eye));
    final bore = scope.own(cylinderBetween(Vector(start.x, eyeWidth / 2 + 2, start.z),
      Vector(start.x, -eyeWidth / 2 - 2, start.z),
      Math.min(boreRadius, 4.5)));
    final result = scope.own(withEye.subtract(bore));
    scope.release(result);
    return result;
  }

  static function buildCylinderInner(start:Vector, end:Vector, rodRadius:Float, eyeRadius:Float, eyeWidth:Float):Part {
    final direction = end.subtract(start).normalized();
    final rodStart = start.subtract(direction.scale(2));
    final rodEnd = end.add(direction.scale(5));
    final scope = Scope();
    defer scope.close();
    final rod = scope.own(cylinderBetween(rodStart, rodEnd, rodRadius));
    final eye = scope.own(pinEye(end.x, end.z, eyeRadius, Math.min(rodRadius * 0.75, 3.2), eyeWidth));
    final withEye = scope.own(rod.combine(eye));
    final bore = scope.own(cylinderBetween(Vector(end.x, eyeWidth / 2 + 2, end.z),
      Vector(end.x, -eyeWidth / 2 - 2, end.z),
      Math.min(rodRadius * 0.75, 3.2)));
    final result = scope.own(withEye.subtract(bore));
    scope.release(result);
    return result;
  }

  static function profilePlate(thickness:Float, outline:Array<Vector>, holes:Array<ExcavatorHole>):Part {
    final plane = Plane(Vector(0, thickness / 2, 0), Vector.X(), SIDE_PLANE_NORMAL);
    final points = [for (point in outline) plane.toWorld(Vector(point.x, point.y, 0))];
    final boundary = Curve.polyline(points, true);
    final holeCurves:Array<Curve> = [];
    var sketch:Null<Sketch> = null;
    try {
      for (item in holes) {
        final center = plane.toWorld(Vector(item.x, item.z, 0));
        holeCurves.push(Curve.circle(item.radius, Plane(center, Vector.X(), SIDE_PLANE_NORMAL)));
      }
      sketch = Sketch.face(boundary, holeCurves, plane);
      final result = sketch.extrude(thickness);
      sketch.close();
      boundary.close();
      for (curve in holeCurves) curve.close();
      return result;
    } catch (error:Exception) {
      sketch?.close();
      boundary.close();
      for (curve in holeCurves) curve.close();
      throw error;
    }
  }

  static function scaleOutline(outline:Array<Vector>,
      anchorX:Float, anchorZ:Float, scaleX:Float, scaleZ:Float):Array<Vector> {
    return [for (point in outline) Vector(anchorX + (point.x - anchorX) * scaleX,
      anchorZ + (point.y - anchorZ) * scaleZ)];
  }

  static function mapProfilePoint(x:Float, z:Float, anchorX:Float, anchorZ:Float, scaleX:Float, scaleZ:Float):Vector {
    return Vector(anchorX + (x - anchorX) * scaleX, 0, anchorZ + (z - anchorZ) * scaleZ);
  }

  static function extendLine(start:Vector, end:Vector, factor:Float):Vector {
    return start.add(end.subtract(start).scale(factor));
  }

  static function addBossPairs(plate:Part,
      bosses:Array<{x:Float, z:Float, radius:Float}>,
      bossLength:Float,
      holes:Array<ExcavatorHole>):Part {
    final scope = Scope();
    defer scope.close();
    final parts:Array<Part> = [scope.own(plate)];
    for (boss in bosses) {
      parts.push(scope.own(cylinderBetween(Vector(boss.x, bossLength / 2, boss.z),
        Vector(boss.x, -bossLength / 2, boss.z),
        boss.radius)));
    }
    final withBosses = fuseAll(scope, parts);
    var result = withBosses;
    for (item in holes) {
      final cutter = scope.own(cylinderBetween(Vector(item.x, bossLength / 2 + 1, item.z),
        Vector(item.x, -bossLength / 2 - 1, item.z),
        item.radius));
      final cut = scope.own(result.subtract(cutter));
      result = cut;
    }
    scope.release(result);
    return result;
  }

  static function fuseAll(scope:Scope, parts:Array<Part>):Part {
    if (parts.length == 0) throw "cannot fuse an empty part list";
    var current = scope.own(parts[0]);
    for (index in 1...parts.length) {
      current = scope.own(current.combine(parts[index]));
    }
    return current;
  }

  static function boxAt(width:Float, depth:Float, height:Float, x:Float, y:Float, bottom:Float):Part {
    final box = Part.box(width, depth, height);
    defer box.close();
    final moved = box.translated(Vector(x, y, bottom));
    return moved;
  }

  static function cylinderBetween(start:Vector, end:Vector, radius:Float):Part {
    final axis = end.subtract(start);
    final length = axis.length();
    final direction = axis.normalized();
    final referenceAxis = Math.abs(direction.dot(Vector.Y())) < 0.9 ? Vector.Y() : Vector.X();
    final reference = direction.cross(referenceAxis).normalized();
    final cylinder = Part.cylinder(radius, length);
    defer cylinder.close();
    final result = cylinder.placed(Location(Plane(start, reference, direction)));
    return result;
  }

  static function pinEye(x:Float, z:Float, outside:Float, inside:Float, width:Float):Part {
    final scope = Scope();
    defer scope.close();
    final outer = scope.own(cylinderBetween(Vector(x, width / 2, z), Vector(x, -width / 2, z), outside));
    final inner = scope.own(cylinderBetween(Vector(x, width / 2 + 1, z), Vector(x, -width / 2 - 1, z), inside));
    final result = scope.own(outer.subtract(inner));
    scope.release(result);
    return result;
  }

  static function hole(x:Float, z:Float, radius:Float):ExcavatorHole return {x: x, z: z, radius: radius};

  public static function main():Void {
    final output = std.process.Environment.arguments().length == 0
      ? "procedural-excavator" : std.process.Environment.arguments()[0];
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    final components = build();
    final metrics:Array<std.json.JsonValue> = [];
    defer {
      for (component in components) component.close();
    }
    for (component in components) {
      final shape = component.part.shape;
      final physical = component.part.massProperties();
      final bounds = shape.bounds();
      final minimum = bounds.get_min();
      final maximum = bounds.get_max();
      metrics.push(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("name", std.json.JsonValue.Text(component.name)),
        std.json.JsonField("solids", std.json.JsonValue.Integer(std.Int64.ofInt(component.part.solidCount()))),
        std.json.JsonField("faces",
          std.json.JsonValue.Integer(std.Int64.ofInt(shape.subshapeCount(CadKit.ShapeKind.Face)))),
        std.json.JsonField("edges",
          std.json.JsonValue.Integer(std.Int64.ofInt(shape.subshapeCount(CadKit.ShapeKind.Edge)))),
        std.json.JsonField("volume", std.json.JsonValue.Number(physical.volume)),
        std.json.JsonField("surfaceArea", std.json.JsonValue.Number(physical.surfaceArea)),
        std.json.JsonField("bounds", std.json.JsonValue.List([
          std.json.JsonValue.Number(minimum.get_x()),
          std.json.JsonValue.Number(minimum.get_y()),
          std.json.JsonValue.Number(minimum.get_z()),
          std.json.JsonValue.Number(maximum.get_x()),
          std.json.JsonValue.Number(maximum.get_y()),
          std.json.JsonValue.Number(maximum.get_z())
        ]))
      ])));
      component.part.exportStep(output + "/" + component.name + ".step");
    }
    println(std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      std.json.JsonField("componentCount", std.json.JsonValue.Integer(std.Int64.ofInt(components.length))),
      std.json.JsonField("components", std.json.JsonValue.List(metrics))
    ])), "  "));
  }
}

package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Hollow, tapered bridge between parallel arm axes. A flat service land has
 * a separate cover; the uninterrupted lower shell carries the load. Cable ports
 * enter the bridge duct without claiming a through-bore in the drive modules.
 * Wall, boss and fastening dimensions are assumed construction.
 */
class CobotArmLink extends MachineComponent {
  public static inline final WALL:Float = 2.5;
  public static inline final CAP:Float = 5;
  public static inline final PORT_RADIUS:Float = 4.5;
  public final seat:AssemblyFrame;
  public final serviceFrame:AssemblyFrame;
  public final serviceLength:Float;
  public final serviceWidth:Float;
  public final inputRadius:Float;
  public final outputRadius:Float;
  public final bridgeStart:Vector;
  public final bridgeEnd:Vector;
  public final bridgeAxis:Vector;
  public final bridgeLength:Float;
  public final faceY:Float;
  public final input:CobotJoint;
  public final output:CobotJoint;
  /** Collision hulls by the link's drawing numbers; shared, never changed. */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final collisionCache = materia.machine.cache.Memo<Array<Array<Float>>>("cobot-link-hulls", 64);
  final inputPad:Float;
  final outputPad:Float;
  final end:Vector;
  final span:Float;

  public function new(drawing:String, a:Float, d:Float, previous:CobotJoint, next:CobotJoint) {
    final nextRadius = next.diameter / 2;
    if (!Math.isFinite(a) || !Math.isFinite(d) || a >= 0
      || nextRadius <= 0) {
      throw "Arm bridge needs finite parallel-axis dimensions and a positive next housing radius";
    }
    super('COBOT-ARM-SHELL-$a-$d-${previous.size}-$nextRadius',
      "Tapered hollow arm link with removable service cover",
      "aluminium 6061",
      true);
    span = -a;
    input = previous;
    output = next;
    // The forearm must also clear the folded-back wrist on the short arm.
    // Retain the original proximal radius there, tapering toward the wrist;
    // the upper arm has room for the broader section.
    inputRadius = previous.diameter * (nextRadius < previous.diameter * 0.4 ? 0.23 : 0.30);
    outputRadius = Math.min(inputRadius, nextRadius * 0.60);
    inputPad = CobotWristMount.hubRadius(previous);
    outputPad = CobotWristMount.hubRadius(next);
    seat = AssemblyFrames.translation(a, 0, d - previous.length);
    end = Vector(a, 0, seat.z - CAP - outputRadius);
    bridgeStart = Vector(-previous.diameter / 2 - inputRadius, 0, CAP + inputRadius);
    bridgeEnd = Vector(a + nextRadius + outputRadius, 0, end.z);
    final delta = bridgeEnd.subtract(bridgeStart);
    bridgeLength = delta.length();
    bridgeAxis = delta.normalized();
    if (bridgeEnd.x >= bridgeStart.x || bridgeLength < 60 || Math.min(inputRadius,
      outputRadius) < 18) {
      throw "Arm bridge has insufficient room for its shell, duct and service cover";
    }
    final minimum = Math.min(inputRadius, outputRadius);
    faceY = minimum * 0.72;
    serviceLength = Math.max(52, bridgeLength * 0.45);
    serviceWidth = Math.max(31.5, minimum * 1.10);
    final origin = bridgeStart.add(delta.scale(0.5)).add(Vector(0, faceY, 0));
    final plane = Plane(origin, bridgeAxis, Vector.Y());
    serviceFrame = AssemblyFrames.fromRotationMatrix(origin.x,
      origin.y,
      origin.z,
      [
        plane.xDirection.x,
        plane.yDirection.x,
        plane.normal.x,
        plane.xDirection.y,
        plane.yDirection.y,
        plane.normal.y,
        plane.xDirection.z,
        plane.yDirection.z,
        plane.normal.z
      ]);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining"), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("axisOffsetA", "mm", null, null, a),
      materia.machine.component.Procurement.ProcurementCodec.requirement("axisOffsetD", "mm", null, null, d),
      materia.machine.component.Procurement.ProcurementCodec.requirement("inputModuleSize", "1", null, null,
        previous.size),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputModuleSize", "1", null, null, next.size)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.compose(seat, AssemblyFrames.axial(0, 0, 0)));
    addConnector("service", Mount, AssemblyFrames.compose(serviceFrame, AssemblyFrames.axial(0, 0, 0)));
    var index = 1;
    for (p in CobotWristMount.points(previous)) {
      addConnector('inputBolt${index++}', Mount,
        AssemblyFrames.axial(p.x, p.y, CAP));
    }
    index = 1;
    for (p in CobotWristMount.points(next)) {
      addConnector('outputBolt${index++}',
        Mount,
        AssemblyFrames.compose(seat, AssemblyFrames.alongY(p.x, p.y, -CAP, 0, 0, -1)));
    }
    for (i in 0...2) {
      final t = i == 0 ? 0.15 : 0.85;
      var p = bridgeStart.add(delta.scale(t));
      p = p.add(Vector(0, -radiusAt(t), 0));
      addConnector(i == 0 ? "cableIn" : "cableOut", Mount, AssemblyFrames.alongY(p.x, p.y, p.z, 0, -1, 0));
    }
    // Preserve the routed exterior rather than filling the bridge's empty elbow.
    final key = materia.project.CanonicalJson.write([
      a,
      d,
      previous.diameter,
      previous.length,
      previous.pocketDiameter,
      next.diameter,
      next.length,
      next.pocketDiameter
    ]);
    final hulls = collisionCache.get(key, () -> collisionPieces());
    addFacet(materia.machine.component.CollisionHullFacet(hulls));
  }

  public function radiusAt(t:Float):Float return inputRadius - 0.5 + (outputRadius - inputRadius) * t;

  /** The convex hulls of the pieces the link is built from, every added feature included, before holes are cut. */
  function collisionPieces():Array<Array<Float>> {
    final hulls:Array<Array<Float>> = [];
    var pieces:Array<materia.cad.parametric.Feature> = [];
    final document = materia.cad.parametric.recording.DocumentBuilder.build(b -> {
      pieces = recordOuterPieces(b).concat(recordCoverBosses(b));
      b.output(b.unionAll(pieces));
    });
    {
      defer document.close();
      for (index in 0...pieces.length) {
        final shape = pieces[index].currentShape();
        if (shape == null) throw "Arm link collision piece was not evaluated";
        final mesh = shape.tessellate(0.03);
        var vertices = mesh.vertices;
        // A world-axis DOP around a long oblique taper can fill tens of mm
        // outside the shell. Construct that piece in its longitudinal frame.
        if (index == 8) {
          vertices = std.bytes.Bytes.alloc(mesh.vertexCount * 24);
          final inverse = AssemblyFrames.inverse(serviceFrame);
          for (i in 0...mesh.vertexCount) {
            final v = AssemblyFrames.transformPoint(inverse,
              mesh.vertices.getDouble(i * 24),
              mesh.vertices.getDouble(i * 24 + 8),
              mesh.vertices.getDouble(i * 24 + 16));
            vertices.setDouble(i * 24, v.x);
            vertices.setDouble(i * 24 + 8, v.y);
            vertices.setDouble(i * 24 + 16, v.z);
          }
        }
        final hull = materia.spatial.ConvexHullVertices.enclosingFromMesh(vertices, mesh.vertexCount, 0.001,
          0.05).vertices;
        if (index == 8) {
          for (i in 0...(hull.length / 3).toInt()) {
            final v = AssemblyFrames.transformPoint(serviceFrame, hull[i * 3], hull[i * 3 + 1], hull[i * 3 + 2]);
            hull[i * 3] = v.x;
            hull[i * 3 + 1] = v.y;
            hull[i * 3 + 2] = v.z;
          }
        }
        hulls.push(hull);
      }
    }
    return hulls;
  }

  override public function revisionFingerprint():Null<String> {
    final inputRevision = input.bom.fingerprint;
    final outputRevision = output.bom.fingerprint;
    if (inputRevision == null || outputRevision == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      inputRevision,
      outputRevision,
      materia.machine.structural.MachinedPlate.frameKey(seat)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    var body = b.label(recordJoined(b, recordOuterPieces(b)), "Outer body");
    if (detail == Envelope) return body;
    // Fuse overlapping duct tools first: a compound of tangent taper/cylinder
    // tools can leave ambiguous internal faces in OCCT's multi-tool subtraction.
    final ends = recordEndPieces(b, WALL);
    ends.push(recordBridge(b, WALL));
    body = b.label(b.cutAll(body, [recordJoined(b, ends)], ["Duct"]), "Hollow body");
    body = recordJoined(b, [body].concat(recordCoverBosses(b)));
    final cuts:Array<materia.cad.parametric.Feature> = [b.placeFrame(recordRoundedPlate(b, serviceLength - 16,
      serviceWidth - 16, WALL + 0.2, 3, -WALL - 0.1), serviceFrame)];
    var labels = ["Service opening"];
    for (k => p in CobotWristMount.points(input)) {
      cuts.push(b.cylinderZ(CobotWristMount.HOLE_RADIUS, -0.1, CAP + 0.1, p.x, p.y));
      cuts.push(b.cylinderZ(4, CAP, CAP + 2 * inputRadius + 1, p.x, p.y));
      labels = labels.concat(['Input M4 ${k + 1}', 'Input access ${k + 1}']);
    }
    for (k => p in CobotWristMount.points(output)) {
      cuts.push(b.cylinderZ(CobotWristMount.HOLE_RADIUS, seat.z - CAP - 0.1, seat.z + 0.1, seat.x + p.x, p.y));
      cuts.push(b.cylinderZ(4, seat.z - CAP - 2 * outputRadius - 1, seat.z - CAP, seat.x + p.x, p.y));
      labels = labels.concat(['Output M4 ${k + 1}', 'Output access ${k + 1}']);
    }
    for (k => p in CobotLinkCover.boltPoints(serviceLength, serviceWidth)) {
      cuts.push(b.placeFrame(b.cylinderZ(1.6, -7.5, 0.1, p.x, p.y), serviceFrame));
      labels.push('Cover thread ${k + 1}');
    }
    for (k => t in [0.15, 0.85]) {
      final p = bridgeStart.add(bridgeEnd.subtract(bridgeStart).scale(t));
      cuts.push(b.cylinderAlong(p.add(Vector(0, -inputRadius - 1, 0)), Vector.Y(), PORT_RADIUS, 0,
        inputRadius + 1));
      labels.push('Port ${k + 1}');
    }
    return b.label(b.cutAll(b.label(body, "Body and bosses"), cuts, labels), "Arm link");
  }

  /** The bosses inside the bridge that the service cover's screws thread into. */
  function recordCoverBosses(b:materia.cad.parametric.recording.DocumentBuilder):Array<materia.cad.parametric.Feature>
    return [for (k => p in CobotLinkCover.boltPoints(serviceLength, serviceWidth))
      b.label(b.placeFrame(b.cylinderZ(3.5, -9, 0, p.x, p.y), serviceFrame), 'Cover boss ${k + 1}')];

  /** Convex construction pieces, covering every added feature before holes are cut. */
  function recordOuterPieces(b:materia.cad.parametric.recording.DocumentBuilder):Array<materia.cad.parametric.Feature> {
    final pieces = recordEndPieces(b, 0);
    pieces.push(recordBridge(b, 0));
    pieces.push(b.label(b.cylinderZ(inputPad, 0, CAP), "Input pad"));
    pieces.push(b.label(b.cylinderZ(outputPad, seat.z - CAP, seat.z, seat.x), "Output pad"));
    pieces.push(b.label(CobotWristMount.recordPilot(b, input, 0, 0, -CobotWristMount.PILOT_DEPTH), "Input pilot"));
    pieces.push(b.label(CobotWristMount.recordPilot(b, output, seat.x, 0, seat.z), "Output pilot"));
    return pieces;
  }

  /** The legs along both joint axes, the turns into the bridge and the balls that round each turn, `inset` in from the outside. */
  function recordEndPieces(b:materia.cad.parametric.recording.DocumentBuilder,
      inset:Float):Array<materia.cad.parametric.Feature> {
    final r0 = inputRadius - inset;
    final r1 = outputRadius - inset;
    final inputTurn = Vector(0, 0, CAP + inputRadius);
    final parts:Array<materia.cad.parametric.Feature> = [
      b.cylinderZ(r0, inset == 0 ? 0 : CAP, CAP + inputRadius),
      b.cylinderZ(r1, end.z, inset == 0 ? seat.z : seat.z - CAP, end.x),
      b.cylinderAlong(inputTurn, Vector.X().scale(-1), r0, 0, -bridgeStart.x),
      b.cylinderAlong(end, Vector.X(), r1, 0, bridgeEnd.x - end.x)
    ];
    // Each turn needs both an outer rounding and its matching inner cavity.
    // Intersecting two hollow cylinders alone leaves the outer quadrant open
    // even though their remaining walls form one connected solid.
    for (pair in [{p: bridgeStart, r: r0}, {p: bridgeEnd, r: r1}, {p: inputTurn, r: r0}, {p: end, r: r1}])
      parts.push(b.sphere(pair.p, pair.r));
    return parts;
  }

  /**
   * The tapered bridge with its flat service land, `inset` in from the outside. Analytic conical faces keep both shell walls
   * well conditioned where the bridge meets the spherical end transitions and the land; it overlaps the end transitions
   * axially, because ending exactly at their equators leaves coincident circular edges that make fragile booleans.
   */
  function recordBridge(b:materia.cad.parametric.recording.DocumentBuilder,
      inset:Float):materia.cad.parametric.Feature {
    final overlap = 1.0;
    final slope = (outputRadius - inputRadius) / bridgeLength;
    final top = bridgeLength + 2 * overlap;
    final taper = materia.cad.parametric.recording.Outline(0, 0).line(inputRadius - 0.5 - inset - slope * overlap, 0)
      .to("taper", outputRadius - 0.5 - inset + slope * overlap, top).line(0, top).close().turned(b);
    final placed = b.placeIn(taper, Plane(bridgeStart.subtract(bridgeAxis.scale(overlap)), Vector.Y(), bridgeAxis));
    final y = faceY - inset;
    final size = 2 * span;
    return b.cutAll(placed, [b.boxBetween(-size, size, y, y + 2 * size, -size, size)], ["Service flat"]);
  }

  /**
   * The pieces fused one at a time, in order. Balanced unions of the tangent end pieces can leave overlapping solids in OCCT
   * even when the compound reports valid topology.
   */
  static function recordJoined(b:materia.cad.parametric.recording.DocumentBuilder,
      parts:Array<materia.cad.parametric.Feature>):materia.cad.parametric.Feature {
    var result = parts[0];
    for (i in 1...parts.length) result = b.add(result, parts[i]);
    return result;
  }

  /** A plate with rounded corners, centred on the Z axis, its underside at `z`. */
  public static function recordRoundedPlate(b:materia.cad.parametric.recording.DocumentBuilder, length:Float,
      width:Float,
      height:Float, radius:Float, z:Float):materia.cad.parametric.Feature {
    final parts:Array<materia.cad.parametric.Feature> = [
      b.boxBetween(-length / 2 + radius, length / 2 - radius, -width / 2, width / 2, z, z + height),
      b.boxBetween(-length / 2, length / 2, -width / 2 + radius, width / 2 - radius, z, z + height)
    ];
    for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        parts.push(b.cylinderZ(radius, z, z + height, x * (length / 2 - radius),
          y * (width / 2 - radius)));
      }
    }
    return recordJoined(b, parts);
  }
}

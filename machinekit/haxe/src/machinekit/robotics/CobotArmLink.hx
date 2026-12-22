package machinekit.robotics;

import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Hollow, tapered bridge between parallel arm axes. A flat service land has
 * a separate cover; the uninterrupted lower shell carries the load. Cable ports
 * enter the bridge duct without claiming a through-bore in the drive modules.
 * Wall, boss and fastening dimensions are assumed construction.
 */
class CobotArmLink extends MachineComponent {
  public static inline var WALL:Float = 2.5;
  public static inline var CAP:Float = 5;
  public static inline var PORT_RADIUS:Float = 4.5;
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
  static final collisionCache = new machinekit.cache.Memo<Array<Array<Float>>>("cobot-link-hulls", 64);
  final inputPad:Float;
  final outputPad:Float;
  final end:Vector;
  final span:Float;

  public function new(drawing:String, a:Float, d:Float, previous:CobotJoint, next:CobotJoint) {
    var nextRadius = next.diameter / 2;
    if (!Math.isFinite(a) || !Math.isFinite(d) || a >= 0
      || nextRadius <= 0) throw "Arm bridge needs finite parallel-axis dimensions and a positive next housing radius";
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
    end = new Vector(a, 0, seat.z - CAP - outputRadius);
    bridgeStart = new Vector(-previous.diameter / 2 - inputRadius, 0, CAP + inputRadius);
    bridgeEnd = new Vector(a + nextRadius + outputRadius, 0, end.z);
    var delta = bridgeEnd.subtract(bridgeStart);
    bridgeLength = delta.length();
    bridgeAxis = delta.normalized();
    if (bridgeEnd.x >= bridgeStart.x || bridgeLength < 60 || Math.min(inputRadius,
      outputRadius) < 18) throw "Arm bridge has insufficient room for its shell, duct and service cover";
    var minimum = Math.min(inputRadius, outputRadius);
    faceY = minimum * 0.72;
    serviceLength = Math.max(52, bridgeLength * 0.45);
    serviceWidth = Math.max(31.5, minimum * 1.10);
    var origin = bridgeStart.add(delta.scale(0.5)).add(new Vector(0, faceY, 0));
    var plane = new Plane(origin, bridgeAxis, Vector.Y());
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
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining"), [
      machinekit.component.Procurement.ProcurementCodec.requirement("axisOffsetA", "mm", null, null, a),
      machinekit.component.Procurement.ProcurementCodec.requirement("axisOffsetD", "mm", null, null, d),
      machinekit.component.Procurement.ProcurementCodec.requirement("inputModuleSize", "1", null, null, previous.size),
      machinekit.component.Procurement.ProcurementCodec.requirement("outputModuleSize", "1", null, null, next.size)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.compose(seat, AssemblyFrames.axial(0, 0, 0)));
    addConnector("service", Mount, AssemblyFrames.compose(serviceFrame, AssemblyFrames.axial(0, 0, 0)));
    var index = 1;
    for (p in CobotWristMount.points(previous)) addConnector('inputBolt${index++}', Mount,
      AssemblyFrames.axial(p.x, p.y, CAP));
    index = 1;
    for (p in CobotWristMount.points(next)) addConnector('outputBolt${index++}',
      Mount,
      AssemblyFrames.compose(seat, AssemblyFrames.alongY(p.x, p.y, -CAP, 0, 0, -1)));
    for (i in 0...2) {
      var t = i == 0 ? 0.15 : 0.85;
      var p = bridgeStart.add(delta.scale(t));
      p = p.add(new Vector(0, -radiusAt(t), 0));
      addConnector(i == 0 ? "cableIn" : "cableOut", Mount, AssemblyFrames.alongY(p.x, p.y, p.z, 0, -1, 0));
    }
    // Preserve the routed exterior rather than filling the bridge's empty elbow.
    var key = materia.project.CanonicalJson.write([
      a,
      d,
      previous.diameter,
      previous.length,
      previous.pocketDiameter,
      next.diameter,
      next.length,
      next.pocketDiameter
    ]);
    var hulls = collisionCache.get(key, () -> collisionPieces());
    addFacet(new machinekit.component.CollisionHullFacet(hulls));
  }

  public function radiusAt(t:Float):Float return inputRadius - 0.5 + (outputRadius - inputRadius) * t;

  /** Consume a solid in the service-cover frame. */
  public function atService(part:Part):Part {
    var m = AssemblyFrames.toRotationMatrix(serviceFrame);
    try {
      var out = part.placed(new Location(new Plane(new Vector(serviceFrame.x, serviceFrame.y, serviceFrame.z),
        new Vector(m[0], m[3], m[6]),
        new Vector(m[2], m[5], m[8]))));
      part.close();
      return out;
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  function flattenTop(part:Part, y:Float):Part {
    var clip = Part.box(span * 4, span * 4, span * 4);
    var placed = clip.placed(new Location(new Plane(new Vector(0, y, 0), Vector.X(), Vector.Y())));
    clip.close();
    return Solids.cut(part, [placed]);
  }

  function bridge(inset:Float):Part {
    // Analytic conical faces keep both shell walls well conditioned where
    // the bridge meets the spherical end transitions and flat service land.
    // Overlap the end transitions axially instead of ending the cone exactly
    // at their equators, where coincident circular edges make fragile booleans.
    var overlap = 1.0, slope = (outputRadius - inputRadius) / bridgeLength;
    var taper = Part.revolve([
      {r: 0.0, z: 0.0},
      {r: inputRadius - 0.5 - inset - slope * overlap, z: 0.0},
      {r: outputRadius - 0.5 - inset + slope * overlap, z: bridgeLength + 2 * overlap},
      {r: 0.0, z: bridgeLength + 2 * overlap}
    ]);
    try {
      var result = taper.placed(new Location(new Plane(bridgeStart.subtract(bridgeAxis.scale(overlap)),
        Vector.Y(),
        bridgeAxis)));
      taper.close();
      return flattenTop(result, faceY - inset);
    } catch (error:Exception) {
      taper.close();
      throw error;
    }
  }

  function endPieces(inset:Float):Array<Part> {
    var r0 = inputRadius - inset, r1 = outputRadius - inset;
    var parts = [
      Part.cylinderSpan(r0, inset == 0 ? 0 : CAP, CAP + inputRadius),
      Part.cylinderSpan(r1, end.z, inset == 0 ? seat.z : seat.z - CAP, end.x)
    ];
    parts.push(Part.cylinderAlong(r0, new Vector(0, 0, CAP + inputRadius), Vector.X().scale(-1), -bridgeStart.x));
    parts.push(Part.cylinderAlong(r1, end, Vector.X(), bridgeEnd.x - end.x));
    // Each turn needs both an outer rounding and its matching inner cavity.
    // Intersecting two hollow cylinders alone leaves the outer quadrant open
    // even though their remaining walls form one connected solid.
    for (pair in [
      {p: bridgeStart, r: r0},
      {p: bridgeEnd, r: r1},
      {p: new Vector(0, 0, CAP + inputRadius), r: r0},
      {p: end, r: r1}
    ]) {
      var ball = Part.sphere(pair.r);
      parts.push(ball.translated(pair.p));
      ball.close();
    }
    return parts;
  }

  /** Preserve the end-transition construction order. Balanced unions of the
   * tangent end pieces can leave overlapping solids in OCCT even when the
   * compound reports valid topology.
   */
  static function joined(parts:Array<Part>):Part {
    var result:Null<Part> = null;
    try {
      var acc = parts[0];
      result = acc;
      for (i in 1...parts.length) {
        var next = acc.combine(parts[i]);
        acc.close();
        parts[i].close();
        acc = next;
        result = acc;
      }
      return acc;
    } catch (error:Exception) {
      if (result != null && !result.shape.isClosed()) result.close();
      for (part in parts) if (!part.shape.isClosed()) part.close();
      throw error;
    }
  }


  public static function roundedPlate(length:Float, width:Float, height:Float, radius:Float, z:Float):Part {
    var parts = [Part.box(length - 2 * radius, width, height), Part.box(length, width - 2 * radius, height)];
    for (x in [-1, 1]) for (y in [-1, 1]) parts.push(Part.cylinderSpan(radius,
      0,
      height,
      x * (length / 2 - radius),
      y * (width / 2 - radius)));
    var plate = joined(parts);
    try {
      var placed = plate.translated(new Vector(0, 0, z));
      plate.close();
      return placed;
    } catch (error:Exception) {
      plate.close();
      throw error;
    }
  }

  /** Convex construction pieces cover every added feature before holes are cut. */
  function outerPieces():Array<Part> {
    var pieces = endPieces(0);
    pieces.push(bridge(0));
    pieces.push(Part.cylinderSpan(inputPad, 0, CAP));
    pieces.push(Part.cylinderSpan(outputPad, seat.z - CAP, seat.z, seat.x));
    var pilot = CobotWristMount.pilot(input);
    pieces.push(pilot.translated(new Vector(0, 0, -CobotWristMount.PILOT_DEPTH)));
    pilot.close();
    pilot = CobotWristMount.pilot(output);
    pieces.push(pilot.translated(new Vector(seat.x, 0, seat.z)));
    pilot.close();
    return pieces;
  }

  function collisionPieces():Array<Array<Float>> {
    var pieces = outerPieces(), hulls:Array<Array<Float>> = [];
    // These bosses are added after hollowing in geometry(), so include them too.
    for (p in CobotLinkCover.boltPoints(serviceLength, serviceWidth)) pieces.push(atService(Part.cylinderSpan(3.5,
      -9,
      0,
      p.x,
      p.y)));
    try {
      for (index in 0...pieces.length) {
        var mesh = pieces[index].shape.tessellate(0.03), vertices = mesh.vertices;
        // A world-axis DOP around a long oblique taper can fill tens of mm
        // outside the shell. Construct that piece in its longitudinal frame.
        if (index == 8) {
          vertices = std.bytes.Bytes.alloc(mesh.vertexCount * 24);
          var inverse = AssemblyFrames.inverse(serviceFrame);
          for (i in 0...mesh.vertexCount) {
            var v = AssemblyFrames.transformPoint(inverse,
              mesh.vertices.getDouble(i * 24),
              mesh.vertices.getDouble(i * 24 + 8),
              mesh.vertices.getDouble(i * 24 + 16));
            vertices.setDouble(i * 24, v.x);
            vertices.setDouble(i * 24 + 8, v.y);
            vertices.setDouble(i * 24 + 16, v.z);
          }
        }
        var hull = cadkit.ConvexHullVertices.enclosingFromMesh(vertices, mesh.vertexCount, 0.001, 0.05).vertices;
        if (index == 8) for (i in 0...(hull.length / 3).toInt()) {
          var v = AssemblyFrames.transformPoint(serviceFrame, hull[i * 3], hull[i * 3 + 1], hull[i * 3 + 2]);
          hull[i * 3] = v.x;
          hull[i * 3 + 1] = v.y;
          hull[i * 3 + 2] = v.z;
        }
        hulls.push(hull);
      }
    } catch (error:Exception) {
      for (piece in pieces) piece.close();
      throw error;
    }
    for (piece in pieces) piece.close();
    return hulls;
  }

  override public function revisionFingerprint():Null<String> {
    var inputRevision = input.bom.fingerprint, outputRevision = output.bom.fingerprint;
    if (inputRevision == null || outputRevision == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      inputRevision,
      outputRevision,
      machinekit.gantry.GantryParts.GantryPlate.frameKey(seat)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var body = b.label(recordJoined(b, recordOuterPieces(b)), "Outer body");
    if (detail == Envelope) return body;
    // Fuse overlapping duct tools first: a compound of tangent taper/cylinder
    // tools can leave ambiguous internal faces in OCCT's multi-tool subtraction.
    var ends = recordEndPieces(b, WALL);
    ends.push(recordBridge(b, WALL));
    body = b.label(b.cutAll(body, [recordJoined(b, ends)], ["Duct"]), "Hollow body");
    var bosses = [body];
    for (k => p in CobotLinkCover.boltPoints(serviceLength, serviceWidth))
      bosses.push(b.label(b.placeFrame(b.cylinderZ(3.5, -9, 0, p.x, p.y), serviceFrame), 'Cover boss ${k + 1}'));
    body = recordJoined(b, bosses);
    var cuts:Array<cadkit.parametric.Feature> = [b.placeFrame(recordRoundedPlate(b, serviceLength - 16,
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
      var p = bridgeStart.add(bridgeEnd.subtract(bridgeStart).scale(t));
      cuts.push(b.cylinderAlong(p.add(new Vector(0, -inputRadius - 1, 0)), Vector.Y(), PORT_RADIUS, 0,
        inputRadius + 1));
      labels.push('Port ${k + 1}');
    }
    return b.label(b.cutAll(b.label(body, "Body and bosses"), cuts, labels), "Arm link");
  }

  /** `outerPieces`, recorded in `b`. */
  function recordOuterPieces(b:cadkit.parametric.recording.DocumentBuilder):Array<cadkit.parametric.Feature> {
    var pieces = recordEndPieces(b, 0);
    pieces.push(recordBridge(b, 0));
    pieces.push(b.label(b.cylinderZ(inputPad, 0, CAP), "Input pad"));
    pieces.push(b.label(b.cylinderZ(outputPad, seat.z - CAP, seat.z, seat.x), "Output pad"));
    pieces.push(b.label(CobotWristMount.recordPilot(b, input, 0, 0, -CobotWristMount.PILOT_DEPTH), "Input pilot"));
    pieces.push(b.label(CobotWristMount.recordPilot(b, output, seat.x, 0, seat.z), "Output pilot"));
    return pieces;
  }

  /** `endPieces`, recorded in `b`. */
  function recordEndPieces(b:cadkit.parametric.recording.DocumentBuilder,
      inset:Float):Array<cadkit.parametric.Feature> {
    var r0 = inputRadius - inset, r1 = outputRadius - inset, inputTurn = new Vector(0, 0, CAP + inputRadius);
    var parts:Array<cadkit.parametric.Feature> = [
      b.cylinderZ(r0, inset == 0 ? 0 : CAP, CAP + inputRadius),
      b.cylinderZ(r1, end.z, inset == 0 ? seat.z : seat.z - CAP, end.x),
      b.cylinderAlong(inputTurn, Vector.X().scale(-1), r0, 0, -bridgeStart.x),
      b.cylinderAlong(end, Vector.X(), r1, 0, bridgeEnd.x - end.x)
    ];
    // Each turn needs both an outer rounding and its matching inner cavity.
    for (pair in [{p: bridgeStart, r: r0}, {p: bridgeEnd, r: r1}, {p: inputTurn, r: r0}, {p: end, r: r1}])
      parts.push(b.sphere(pair.p, pair.r));
    return parts;
  }

  /** `bridge`, recorded in `b`. */
  function recordBridge(b:cadkit.parametric.recording.DocumentBuilder, inset:Float):cadkit.parametric.Feature {
    var overlap = 1.0, slope = (outputRadius - inputRadius) / bridgeLength, top = bridgeLength + 2 * overlap;
    var taper = new cadkit.parametric.recording.Outline(0, 0).line(inputRadius - 0.5 - inset - slope * overlap, 0)
      .to("taper", outputRadius - 0.5 - inset + slope * overlap, top).line(0, top).close().turned(b);
    var placed = b.placeIn(taper, new Plane(bridgeStart.subtract(bridgeAxis.scale(overlap)), Vector.Y(), bridgeAxis));
    var y = faceY - inset, size = 2 * span;
    return b.cutAll(placed, [b.boxBetween(-size, size, y, y + 2 * size, -size, size)], ["Service flat"]);
  }

  /** `joined`, recorded in `b`: the pieces fused one at a time, in order. */
  static function recordJoined(b:cadkit.parametric.recording.DocumentBuilder,
      parts:Array<cadkit.parametric.Feature>):cadkit.parametric.Feature {
    var result = parts[0];
    for (i in 1...parts.length) result = b.add(result, parts[i]);
    return result;
  }

  /** `roundedPlate`, recorded in `b`. */
  public static function recordRoundedPlate(b:cadkit.parametric.recording.DocumentBuilder, length:Float, width:Float,
      height:Float, radius:Float, z:Float):cadkit.parametric.Feature {
    var parts:Array<cadkit.parametric.Feature> = [
      b.boxBetween(-length / 2 + radius, length / 2 - radius, -width / 2, width / 2, z, z + height),
      b.boxBetween(-length / 2, length / 2, -width / 2 + radius, width / 2 - radius, z, z + height)
    ];
    for (x in [-1, 1]) for (y in [-1, 1]) parts.push(b.cylinderZ(radius, z, z + height, x * (length / 2 - radius),
      y * (width / 2 - radius)));
    return recordJoined(b, parts);
  }
}

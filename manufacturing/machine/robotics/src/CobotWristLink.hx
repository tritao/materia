package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** A hollow structural elbow between perpendicular wrist modules. The section is
 * sized from the modules, independently of the gap between them. A saddle relief
 * follows the next module's envelope; the inner cavity stops one wall before that
 * relief. Both DH mating planes stay fixed. Dimensions are assumed construction,
 * not a bearing or fatigue rating.
 */
class CobotWristLink extends MachineComponent {
  public static inline final CLEARANCE:Float = 1.5;
  public static inline final WALL:Float = 2.5;
  public static inline final HUB_DEPTH:Float = 5;
  public final seat:AssemblyFrame;
  public final radius:Float;
  final axis:Vector;
  final route:Array<Vector>;

  public function new(drawing:String, d:Float, alpha:Float, public final input:CobotJoint,
      public final output:CobotJoint) {
    if (!Math.isFinite(d) || !Math.isFinite(alpha) || Math.abs(Math.abs(alpha) - Math.PI / 2)
      > 1e-9) {
      throw "Wrist elbow needs a finite offset and perpendicular module axes";
    }
    final length = d - input.length;
    final gap = length - output.diameter / 2;
    if (gap < HUB_DEPTH
      + CLEARANCE + 2 * WALL) {
      throw "Wrist elbow needs room for its hub, clearance and two structural walls";
    }
    super('COBOT-WRIST-${Dimension.format(d)}-${Dimension.format(alpha)}-${input.size}-${output.size}',
      "Hollow wrist elbow with relieved saddle and locating hubs",
      "aluminium 6061",
      true);
    radius = Math.min(input.diameter, output.diameter) * 0.42;
    seat = AssemblyFrame(0, 0, length, Math.sin(alpha / 2), 0, 0, Math.cos(alpha / 2));
    // The constructor accepts only quarter turns. Use exact CAD axes rather
    // than a residual cos(pi/2) at coincident mounting planes.
    axis = Vector(0, alpha > 0 ? -1 : 1, 0);
    final reach = HUB_DEPTH + radius / 2;
    route = [
      Vector(0, 0, reach),
      Vector(-axis.x * reach, -axis.y * reach, reach),
      Vector(-axis.x * reach, -axis.y * reach, length)
    ];
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining"), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("offset", "mm", null, null, d),
      materia.machine.component.Procurement.ProcurementCodec.requirement("angle", "rad", null, null, alpha),
      materia.machine.component.Procurement.ProcurementCodec.requirement("inputModuleSize", "1", null, null,
        input.size),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputModuleSize", "1", null, null,
        output.size)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.compose(seat, AssemblyFrames.axial(0, 0, 0)));
    var index = 1;
    for (point in CobotWristMount.points(input)) {
      addConnector('inputBolt${index++}',
        Mount,
        AssemblyFrames.axial(point.x, point.y, HUB_DEPTH));
    }
    index = 1;
    for (point in CobotWristMount.points(output)) {
      addConnector('outputBolt${index++}',
        Mount,
        AssemblyFrames.compose(seat, AssemblyFrames.alongY(point.x, point.y, -HUB_DEPTH, 0, 0, -1)));
    }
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

  /** Broad elbow before the saddle is relieved. The end caps remain solid. */
  function envelope(b:materia.cad.parametric.recording.DocumentBuilder, section:Float,
      inset:Float):materia.cad.parametric.Feature {
    final pieces:Array<materia.cad.parametric.Feature> = [b.cylinderZ(section, inset, route[0].z)];
    for (i in 0...route.length) {
      pieces.push(b.sphere(route[i], section));
      if (i < route.length - 1) {
        final delta = route[i + 1].subtract(route[i]);
        if (delta.length() > 1e-6) pieces.push(b.cylinderAlong(route[i], delta, section, 0, delta.length()));
      }
    }
    pieces.push(b.cylinderAlong(route[route.length - 1], axis, section, 0, HUB_DEPTH + radius / 2 - inset));
    // The broad bend crosses the input plane. Trim the outside and cavity
    // independently so the housing stays clear and the input hub stays closed.
    final half = 3 * input.diameter;
    return b.intersect(b.unionAll(pieces), b.boxBetween(-half, half, -half, half, inset, inset + seat.z + 4 * radius));
  }

  /** Keep the entire next housing and its rotating face out of the shell. */
  function relief(b:materia.cad.parametric.recording.DocumentBuilder, extra:Float):materia.cad.parametric.Feature {
    final clearance = CLEARANCE + extra;
    return b.cylinderAlong(seat3().subtract(axis.scale(clearance)), axis, output.diameter / 2 + clearance, 0,
      output.length + 2 * radius + 2 * clearance);
  }

  function seat3():Vector return Vector(seat.x, seat.y, seat.z);

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    var body = b.cutAll(envelope(b, radius, 0), [relief(b, 0)], ["Relief"]);
    if (detail != Envelope) {
      // Expanding the exclusion as well as shrinking the cavity leaves a wall
      // along the concave saddle, rather than cutting the hollow shell open.
      final cavity = b.cutAll(envelope(b, radius - WALL, HUB_DEPTH), [relief(b, WALL)], ["Cavity relief"]);
      body = b.cutAll(body, [cavity], ["Cavity"]);
    }
    final pieces:Array<materia.cad.parametric.Feature> = [
      b.label(body, "Shell"),
      b.label(softenedHub(b, CobotWristMount.hubRadius(input), 0), "Input hub"),
      b.label(atOutput(b, softenedHub(b, CobotWristMount.hubRadius(output), -HUB_DEPTH)), "Output hub"),
      b.label(CobotWristMount.recordPilot(b, input, 0, 0, -CobotWristMount.PILOT_DEPTH), "Input pilot"),
      b.label(atOutput(b, CobotWristMount.recordPilot(b, output, 0, 0, 0)), "Output pilot")
    ];
    final holes:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (k => point in CobotWristMount.points(input)) {
      holes.push(b.cylinderZ(CobotWristMount.HOLE_RADIUS, -0.1, HUB_DEPTH + 0.1, point.x, point.y));
      labels.push('Input M4 ${k + 1}');
      holes.push(b.cylinderZ(4, HUB_DEPTH, HUB_DEPTH + 4.5, point.x, point.y));
      labels.push('Input access ${k + 1}');
    }
    for (k => point in CobotWristMount.points(output)) {
      holes.push(atOutput(b, b.cylinderZ(CobotWristMount.HOLE_RADIUS, -HUB_DEPTH - 0.1, 0.1, point.x, point.y)));
      labels.push('Output M4 ${k + 1}');
      holes.push(atOutput(b, b.cylinderZ(4, -HUB_DEPTH - 4.5, -HUB_DEPTH, point.x, point.y)));
      labels.push('Output access ${k + 1}');
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Link body"), holes, labels), "Wrist link");
  }

  /** A hub `HUB_DEPTH` deep from `z`, its edges broken by a turned bevel. */
  static function softenedHub(b:materia.cad.parametric.recording.DocumentBuilder, radius:Float,
      z:Float):materia.cad.parametric.Feature {
    // A turned edge break remains well conditioned where the shell and
    // screw pockets join the hub; a toroidal fillet there creates sliver faces.
    final bevel = 1.0;
    return materia.cad.parametric.recording.Outline(0, z).line(radius - bevel, z).line(radius, z + bevel).to("hub",
      radius, z + HUB_DEPTH - bevel)
      .line(radius - bevel, z + HUB_DEPTH).line(0, z + HUB_DEPTH).close().turned(b);
  }

  /** `feature`, authored in the next module's frame, placed there. */
  function atOutput(b:materia.cad.parametric.recording.DocumentBuilder,
      feature:materia.cad.parametric.Feature):materia.cad.parametric.Feature {
    final x = AssemblyFrames.transformVector(seat, 1, 0, 0);
    return b.placeIn(feature, Plane(seat3(), Vector(x.x, x.y, x.z), axis));
  }
}

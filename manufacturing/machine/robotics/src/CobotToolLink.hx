package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Rotating terminal housing between the sixth module and its tool flange.
 * Smooth, hollow, and tapered to the flange diameter, with a closed mounting
 * face at either end. Its extent accounts for the module and flange thickness
 * already present in the DH chain. It is assumed construction, not vendor CAD.
 */
class CobotToolLink extends MachineComponent {
  public static inline final WALL:Float = 2.5;
  public static inline final END_DEPTH:Float = 9;
  public static inline final CLOCKING:Float = Math.PI / 12;
  public static inline final ACCESS_RADIUS:Float = 3.75;
  public final length:Float;
  public final inputRadius:Float;
  public final outputRadius:Float;
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null || module.bom.fingerprint == null || flange.bom.fingerprint == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      module.bom.fingerprint,
      flange.bom.fingerprint,
      materia.machine.component.ComponentNumberKey.encode(length)
    ].join("|"), 1);
  }

  public function new(drawing:String, d:Float, public final module:CobotJoint, public final flange:RobotFlange) {
    final length = d - module.length - flange.thickness;
    if (!Math.isFinite(length) || length <= CobotWristLink.HUB_DEPTH
      + END_DEPTH + 2 * WALL) {
      throw "Tool housing needs room for its mounting faces and hollow shell";
    }
    super(drawing,
      "Tapered rotating tool-flange housing",
      "aluminium 6061",
      true);
    this.length = length;
    inputRadius = CobotWristMount.hubRadius(module);
    outputRadius = flange.flangeDiameter / 2;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining"), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("offset", "mm", null, null, d),
      materia.machine.component.Procurement.ProcurementCodec.requirement("moduleSize", "1", null, null, module.size),
      materia.machine.component.Procurement.ProcurementCodec.requirement("flangePitchCircle", "mm", null, null,
        flange.boltCircleDiameter)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    if (Math.min(inputRadius, outputRadius) <= WALL + 2) throw "Tool housing has no room for a structural shell";
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(0, 0, length));
    // Clock the six M4 access holes 15 degrees from the four M6 flange
    // receivers, retaining at least 1 mm of web on the smallest module.
    final flangeScrew = flange.mountScrewPart(16);
    for (a in CobotWristMount.points(module, CLOCKING)) {
      for (b in flange.boltPattern()) {
        final distance = Math.sqrt(Math.pow(a.x - b.x, 2) + Math.pow(a.y - b.y, 2));
        if (distance < ACCESS_RADIUS + (flangeScrew.diameter
          + 0.2) / 2 + 1) {
          throw "Tool housing access holes collide with its flange mounting pattern";
        }
      }
    }
    var index = 1;
    for (point in CobotWristMount.points(module, CLOCKING)) {
      addConnector('inputBolt${index++}',
        Mount,
        AssemblyFrames.axial(point.x, point.y, CobotWristLink.HUB_DEPTH));
    }
  }

  /** Smoothstep gives a straight tangent at both ends of the taper. */
  public function radiusAt(z:Float):Float {
    final t = z / length;
    return inputRadius + (outputRadius - inputRadius) * t * t * (3 - 2 * t);
  }

  /** The tapered shell, `inset` inside the outer surface, lofted through seven circles. */
  function shell(b:materia.cad.parametric.recording.DocumentBuilder, inset:Float):materia.cad.parametric.Feature {
    final low = inset == 0 ? 0 : CobotWristLink.HUB_DEPTH;
    final high = inset == 0 ? length : length - END_DEPTH;
    return b.loft([for (i in 0...7) {
      final z = low + (high - low) * i / 6;
      b.wire(b.circle(radiusAt(z) - inset, Plane.XY().offset(z)));
    }]);
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.label(shell(b, 0), "Housing");
    final holes:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    if (detail != Envelope) {
      holes.push(shell(b, WALL));
      labels.push("Cavity");
    }
    for (k => point in CobotWristMount.points(module, CLOCKING)) {
      holes.push(b.cylinderZ(CobotWristMount.HOLE_RADIUS, -0.1, CobotWristLink.HUB_DEPTH + 0.1, point.x, point.y));
      labels.push('Input M4 ${k + 1}');
      holes.push(b.cylinderZ(ACCESS_RADIUS, CobotWristLink.HUB_DEPTH, length + 0.1, point.x, point.y));
      labels.push('Input access ${k + 1}');
    }
    final screw = flange.mountScrewPart(16);
    for (k => point in flange.boltPattern()) {
      holes.push(b.cylinderZ((screw.diameter + 0.2) / 2, length - 7.5, length + 0.1, point.x, point.y));
      labels.push('Flange thread ${k + 1}');
    }
    final pilot = CobotWristMount.recordPilot(b, module, 0, 0, -CobotWristMount.PILOT_DEPTH);
    return b.label(b.cutAll(b.label(b.unionAll([body, pilot]), "Housing and pilot"), holes, labels),
      "Terminal housing");
  }
}

package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** Tube and end caps between offset joint seats. The outgoing seat removes the
 * preceding housing's axial length from the DH transform; that length is already
 * present in its rotor face. The tube passes outside the housing radii.
 */
class CobotLink extends MachineComponent {
  public final seat:AssemblyFrame;
  public final radius:Float;
  public final wall:Float;
  public final cap:Float;
  public final inputPadRadius:Float;
  public final outputPadRadius:Float;
  final route:Array<Vector>;

  public function new(a:Float, d:Float, alpha:Float, previous:CobotJoint, nextRadius:Float) {
    var radius = Math.max(12, previous.diameter * 0.23);
    final cap = 4.0;
    if (Math.abs(a) < 1e-9 && Math.abs(alpha) > 1e-9) {
      final gap = d - previous.length - nextRadius;
      if (!(gap > cap)) throw "Cobot module seats leave no room for their link";
      radius = Math.min(radius, (gap - cap) * 0.8);
      if (radius < 12) throw "Cobot tube section is too small; use a relieved structural elbow";
    }
    // Wider links use a lightweight 2 mm shell rather than scaling their wall with diameter.
    final wall = Math.max(1, Math.min(2, radius * 0.12));
    final seat:AssemblyFrame = AssemblyFrame(a, 0, d - previous.length, Math.sin(alpha / 2), 0, 0,
      Math.cos(alpha / 2));
    super('COBOT-LINK-${Dimension.format(a)}-${Dimension.format(d)}-${Dimension.format(alpha)}-'
      + '${Dimension.format(previous.diameter)}x${Dimension.format(previous.length)}-${Dimension.format(nextRadius)}',
      "Offset cobot tube link",
      "aluminium 6061",
      true);
    this.seat = seat;
    this.radius = radius;
    this.wall = wall;
    this.cap = cap;
    inputPadRadius = previous.diameter * 0.35;
    outputPadRadius = nextRadius * 0.7;
    final axis = AssemblyFrames.transformVector(seat, 0, 0, 1);
    final end = Vector(seat.x - axis.x * (cap + radius),
      seat.y - axis.y * (cap + radius),
      seat.z - axis.z * (cap + radius));
    final start = Vector(0, 0, cap + radius);
    if (a < 0 && Math.abs(alpha) < 1e-9) {
      // Parallel shoulder/elbow axes: leave both housings radially before
      // crossing from the rotor side of one to the stator side of the next.
      route = [
        start,
        Vector(-previous.diameter / 2 - radius, 0, start.z),
        Vector(a + nextRadius + radius, 0, end.z),
        end
      ];
    } else if (Math.abs(alpha) > 1e-9) {
      // Stay on the outside of the next stator plane before rising
      // alongside it; a diagonal would cut through the housing rim.
      route = [start, Vector(end.x, end.y, start.z), end];
    } else {
      route = [start, end];
    }
    addFacet(materia.machine.component.ProcurementIntent(Make("welding and machining")));
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.compose(seat, AssemblyFrames.axial(0, 0, 0)));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final axis = AssemblyFrames.transformVector(seat, 0, 0, 1);
    final along = Vector(axis.x, axis.y, axis.z);
    function back(distance:Float):Vector return Vector(seat.x - axis.x * distance, seat.y - axis.y * distance,
      seat.z - axis.z * distance);
    final parts:Array<materia.cad.parametric.Feature> = [
      b.label(b.cylinderZ(radius, 0, cap + radius), "Input cap"),
      b.label(b.cylinderAlong(back(cap + radius), along, radius, 0, cap + radius), "Output cap"),
      b.label(b.cylinderZ(inputPadRadius, 0, cap), "Input pad"),
      b.label(b.cylinderAlong(back(cap), along, outputPadRadius, 0, cap), "Output pad")
    ];
    final holes:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    // Spherical bends join the tube tangentially instead of leaving intersecting cylinder rims.
    for (i in 1...route.length - 1) {
      parts.push(b.label(b.sphere(route[i], radius), 'Bend $i'));
      if (detail != Envelope) {
        holes.push(b.sphere(route[i], radius - wall));
        labels.push('Bend bore $i');
      }
    }
    for (i in 0...route.length - 1) {
      final start = route[i];
      final end = route[i + 1];
      final delta = Vector(end.x - start.x, end.y - start.y, end.z - start.z);
      final length = Math.sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z);
      if (length <= 1e-6) continue;
      parts.push(b.label(b.cylinderAlong(start, delta, radius, 0, length), 'Tube $i'));
      if (detail != Envelope && length > 2 * wall) {
        holes.push(b.cylinderAlong(start, delta, radius - wall, wall, length - wall));
        labels.push('Bore $i');
      }
    }
    final body = b.label(b.unionAll(parts), "Link");
    return holes.length == 0 ? body : b.label(b.cutAll(body, holes, labels), "Hollow link");
  }
}

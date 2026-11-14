package machinekit.robotics;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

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
    var cap = 4.0;
    if (Math.abs(a) < 1e-9 && Math.abs(alpha) > 1e-9) {
      var gap = d - previous.length - nextRadius;
      if (!(gap > cap)) throw "Cobot module seats leave no room for their link";
      radius = Math.min(radius, (gap - cap) * 0.8);
      if (radius < 12) throw "Cobot tube section is too small; use a relieved structural elbow";
    }
    // Wider links use a lightweight 2 mm shell rather than scaling their wall with diameter.
    var wall = Math.max(1, Math.min(2, radius * 0.12));
    var seat:AssemblyFrame = {
      x: a,
      y: 0,
      z: d - previous.length,
      qx: Math.sin(alpha / 2),
      qy: 0,
      qz: 0,
      qw: Math.cos(alpha / 2)
    };
    super(
      'COBOT-LINK-${Dimension.format(a)}-${Dimension.format(d)}-${Dimension.format(alpha)}-'
      + '${Dimension.format(previous.diameter)}x${Dimension.format(previous.length)}-${Dimension.format(nextRadius)}',
      "Offset cobot tube link",
      "aluminium 6061",
      true
    );
    addFacet(new machinekit.component.ProcurementIntent(Make("welding and machining")));
    this.seat = seat;
    this.radius = radius;
    this.wall = wall;
    this.cap = cap;
    inputPadRadius = previous.diameter * 0.35;
    outputPadRadius = nextRadius * 0.7;
    addConnector("start", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.compose(seat, AssemblyFrames.axial(0, 0, 0)));
    var axis = AssemblyFrames.transformVector(seat, 0, 0, 1);
    var end = new Vector(
      seat.x - axis.x * (cap + radius),
      seat.y - axis.y * (cap + radius),
      seat.z - axis.z * (cap + radius)
    );
    var start = new Vector(0, 0, cap + radius);
    if (a < 0 && Math.abs(alpha) < 1e-9) {
      // Parallel shoulder/elbow axes: leave both housings radially before
      // crossing from the rotor side of one to the stator side of the next.
      route = [
        start,
        new Vector(-previous.diameter / 2 - radius, 0, start.z),
        new Vector(a + nextRadius + radius, 0, end.z),
        end
      ];
    } else if (Math.abs(alpha) > 1e-9) {
      // Stay on the outside of the next stator plane before rising
      // alongside it; a diagonal would cut through the housing rim.
      route = [start, new Vector(end.x, end.y, start.z), end];
    } else route = [start, end];
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var axis = AssemblyFrames.transformVector(seat, 0, 0, 1), along = new Vector(axis.x, axis.y, axis.z);
    function back(distance:Float):Vector return new Vector(seat.x - axis.x * distance, seat.y - axis.y * distance, seat.z - axis.z * distance);
    var parts:Array<cadkit.parametric.Feature> = [
      b.label(b.cylinderZ(radius, 0, cap + radius), "Input cap"),
      b.label(b.cylinderAlong(back(cap + radius), along, radius, 0, cap + radius), "Output cap"),
      b.label(b.cylinderZ(inputPadRadius, 0, cap), "Input pad"),
      b.label(b.cylinderAlong(back(cap), along, outputPadRadius, 0, cap), "Output pad")
    ];
    var holes:Array<cadkit.parametric.Feature> = [], labels:Array<String> = [];
    // Spherical bends join the tube tangentially instead of leaving intersecting cylinder rims.
    for (i in 1...route.length - 1) {
      parts.push(b.label(b.sphere(route[i], radius), 'Bend $i'));
      if (detail != Envelope) {
        holes.push(b.sphere(route[i], radius - wall));
        labels.push('Bend bore $i');
      }
    }
    for (i in 0...route.length - 1) {
      var start = route[i], end = route[i + 1];
      var delta = new Vector(end.x - start.x, end.y - start.y, end.z - start.z);
      var length = Math.sqrt(delta.x * delta.x + delta.y * delta.y + delta.z * delta.z);
      if (length <= 1e-6) continue;
      parts.push(b.label(b.cylinderAlong(start, delta, radius, 0, length), 'Tube $i'));
      if (detail != Envelope && length > 2 * wall) {
        holes.push(b.cylinderAlong(start, delta, radius - wall, wall, length - wall));
        labels.push('Bore $i');
      }
    }
    var body = b.label(b.unionAll(parts), "Link");
    return holes.length == 0 ? body : b.label(b.cutAll(body, holes, labels), "Hollow link");
  }
}

package machinekit.robotics;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Prototype split collar following the generic terminal housing taper.
    0.5 mm radial clearance reserves a liner; grip/preload and shell strength are unvalidated. */
class CobotToolServiceMount extends MachineComponent {
  public final housing:CobotToolLink;
  public final cap:Bool;
  public final centre:Float;
  public final radius:Float;
  public function new(housing:CobotToolLink, cap:Bool) {
    super('TOOL-SERVICE-COLLAR-${housing.designation}-$cap',
      "Prototype tool-service split collar " + (cap ? "socket half" : "lower half"),
      "aluminium 6061",
      true);
    this.housing = housing;
    this.cap = cap;
    centre = housing.length / 2;
    if (housing.length < 16) throw "Terminal housing too short for service collar";
    radius = Math.max(housing.radiusAt(centre - 6), housing.radiusAt(centre + 6)) + 0.5;
    addFacet(new machinekit.component.ProcurementIntent(Make("3D printing")));
    addConnector("housing", Mount, AssemblyFrames.identity());
    addConnector("socketMount",
      Mount,
      AssemblyFrames.fromRotationMatrix(0, radius + 8, centre, [1, 0, 0, 0, 0, 1, 0, -1, 0]));
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):cadkit.parametric.Feature
      return b.boxBetween(x - dx / 2, x + dx / 2, y - dy / 2, y + dy / 2, z, z + dz);
    var sections:Array<cadkit.parametric.Feature> = [for (i in 0...5) {
      var z = centre - 6.1 + 12.2 * i / 4;
      b.wire(b.circle(housing.radiusAt(z) + 0.5, Plane.XY().offset(z)));
    }];
    var ring = b.label(b.cutAll(b.label(b.cylinderZ(radius + 4, centre - 6, centre + 6), "Ring"), [b.loft(sections)],
      ["Housing taper"]), "Tapered ring");
    // Half separation leaves 0.4 mm across the split before clamping.
    var half = box(0, cap ? (radius + 12) / 2 + 0.1 : -(radius + 12) / 2 - 0.1, centre - 6, (radius + 12) * 2,
      radius + 12 - 0.2, 12);
    var pieces:Array<cadkit.parametric.Feature> = [b.label(b.intersect(ring, half),
      cap ? "Socket half" : "Lower half")];
    for (k => x in [-radius - 5, radius + 5]) {
      pieces.push(b.label(box(x, cap ? 3.1 : -3.1, centre - 6, 10, 5.8, 12),
        'Clamp lug ${k + 1}'));
    }
    if (cap) {
      pieces.push(b.label(box(0, radius + 6, centre - 14, 32, 4, 28), "Socket plate"));
      var low = Math.sqrt(Math.pow(radius + 4, 2) - 13 * 13) - 1;
      for (k => x in [-10.0, 10.0]) {
        pieces.push(b.label(box(x, (low + radius + 8) / 2, centre - 6, 6, radius + 8 - low,
          12), 'Socket rib ${k + 1}'));
      }
    }
    var tools:Array<cadkit.parametric.Feature> = [], labels:Array<String> = [];
    for (k => x in [-radius - 5, radius + 5]) {
      tools.push(b.cylinderAlong(new Vector(x, -8, centre), Vector.Y(), 1.7, 0, 16));
      labels.push('Clamp screw ${k + 1}');
    }
    if (cap) {
      for (x in [-10.0, 10.0]) {
        for (z in [-9.0, 9.0]) {
          tools.push(b.cylinderAlong(new Vector(x, radius + 3, centre + z), Vector.Y(), 1.25, 0, 6));
          labels.push('Socket screw ${tools.length - 2}');
        }
      }
    }
    return b.label(b.cutAll(b.label(b.unionAll(pieces), "Collar"), tools, labels), "Drilled collar");
  }
}

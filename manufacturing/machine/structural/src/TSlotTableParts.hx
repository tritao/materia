package materia.machine.structural;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.threads.ThreadSpec;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement;
import materia.machine.component.ProcurementIntent;
import materia.machine.structural.TSlotTable.TableTopMount;

/** Shared primitives for the generator; all sizes are mm. */
class TSlotTableParts {
  /** A bore on the Z axis with its thread on the wall, as a tool recorded in `b`. */
  public static function threadBore(b:DocumentBuilder, radius:Float, from:Float, to:Float, thread:ThreadSpec):Feature
    return b.thread(b.cylinderZ(radius, from, to), "cyl.side", thread, AxisMinimum);
}

/** Local X extends away from the leg, Z=0 touches the rail underside. */
class TableAngle extends MachineComponent {
  public function new(public final span:Float, public final thickness:Float, public final width:Float,
      public final hole:Float) {
    super('TABLE-ANGLE-$span-$thickness-$width-D$hole', "Drilled table angle", "aluminium 6061", true);
    addFacet(ProcurementIntent(Make("cutting and drilling")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final horizontal = b.label(b.boxBetween(0, span, -width / 2, width / 2, -thickness, 0), "Horizontal leg");
    final vertical = b.label(b.boxBetween(0, thickness, -width / 2, width / 2, -span, 0), "Vertical leg");
    final holes:Array<Feature> = [
      b.cylinderZ(hole / 2, -thickness - 0.1, 0.1, span / 2, 0),
      b.cylinderAlong(Vector(0, 0, -span / 2), Vector.X(), hole / 2, -0.1, thickness + 0.1)
    ];
    return b.label(b.cutAll(b.label(b.unionAll([horizontal, vertical]), "Angle"), holes, ["Bottom hole", "Side hole"]),
      "Drilled angle");
  }
}

/** An end-loaded plate nut occupies only the undercut, not the slot throat. */
class TableSlotNut extends MachineComponent {
  public function new(final hardware:TSlotTableHardware) {
    super('TABLE-SLOT-NUT-${hardware.boltSize}-${hardware.nutLength}x${hardware.nutWidth}x${hardware.nutThickness}',
      "End-loaded threaded slot plate nut",
      "steel",
      true);
    addFacet(ProcurementIntent(Buy(null, null, null)));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final screw = hardware.screwSpec();
    final x = hardware.nutLength / 2;
    final y = hardware.nutWidth / 2;
    final top = hardware.nutThickness;
    final thread = materia.machine.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
    return b.label(b.cutAll(b.label(b.boxBetween(-x, x, -y, y, 0, top), "Body"),
      [TSlotTableParts.threadBore(b, screw.diameter / 2, -0.1, top + 0.1, thread)], ["Thread"]), "Tapped nut");
  }
}

class TableTop extends MachineComponent {
  final mounts:Array<TableTopMount>;
  public function new(final width:Float, final depth:Float, final thickness:Float, mounts:Array<TableTopMount>) {
    this.mounts = [for (m in mounts) {
      x: m.x, y: m.y, clearance: m.clearance, counterbore: m.counterbore, depth: m.depth
    }];
    super(numberFor(width, depth, thickness, this.mounts),
      "Drilled steel table top",
      "steel",
      true);
    addFacet(ProcurementIntent(Make("cutting and drilling")));
  }
  /** Its plate size when that is exact and short, else its geometry's identity: the plate and every drilled mount. */
  static function numberFor(width:Float, depth:Float, thickness:Float, mounts:Array<TableTopMount>):String {
    final sizes = [width, depth, thickness];
    final readable = "TABLE-TOP-" + [for (size in sizes) materia.machine.component.Dimension.format(size)].join("x");
    var exact = mounts.length == 0;
    for (size in sizes) {
      if (Float.parse(materia.machine.component.Dimension.format(size).trim()).unwrapOr(Float.NaN) != size)
        exact = false;
    }
    if (exact && readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH) return readable;
    return materia.machine.component.PartNumbers.geometry("TABLE-TOP", "drilled",
      materia.machine.component.PartNumbers.exactKey(sizes) + materia.machine.component.PartNumbers.exactKey(mounts));
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final top = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, thickness), "Top");
    if (mounts.length == 0) return top;
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    for (k => m in mounts) {
      tools.push(b.cylinderZ(m.clearance / 2, -0.1, thickness + 0.1, m.x, m.y));
      labels.push('Mount ${k + 1}');
      tools.push(b.cylinderZ(m.counterbore / 2, thickness - m.depth, thickness + 0.1, m.x, m.y));
      labels.push('Mount ${k + 1} counterbore');
    }
    return b.label(b.cutAll(top, tools, labels), "Mounts");
  }
}

class TableExtrusion extends MachineComponent {
  final foot:Null<TSlotTableHardware>;
  public function new(final profile:TSlotExtrusion, final length:Float, ?foot:TSlotTableHardware) {
    this.foot = foot;
    super('TABLE-${profile.designation}-L$length' + (foot
      == null ? "" : '-TAP-${foot.footThread}-${foot.footEngagement}'),
      foot == null ? "Table extrusion" : "Table post with tapped foot bore",
      "aluminium 6061",
      true);
    // Stock extrusion cut to length; tapping the foot bore is a shop operation, not a part of its own.
    addFacet(ProcurementIntent(Buy(null, null, null)));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) {
      return b.label(b.boxBetween(-profile.size / 2, profile.size / 2, -profile.height / 2,
        profile.height / 2, 0, length), "Envelope");
    }
    final body = profile.record(b, length);
    final hardware = foot;
    if (hardware == null) return body;
    final screw = hardware.footSpec();
    final thread = materia.machine.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
    return b.label(b.cutAll(body, [TSlotTableParts.threadBore(b, screw.tapDrill / 2, -0.1, hardware.footEngagement + 2,
      thread)], ["Foot thread"]), "Tapped post");
  }
}

/** Rear strap: local Y joins the hole centres; Z points outward from the table. */
class TableRearBrace extends MachineComponent {
  public function new(final length:Float, final width:Float, final thickness:Float, final hole:Float) {
    super('TABLE-REAR-BRACE-$length-$width-$thickness-D$hole', "Drilled rear diagonal strap", "steel", true);
    addFacet(ProcurementIntent(Make("cutting and drilling")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final strap = b.label(b.boxBetween(-width / 2, width / 2, -width / 2, length + width / 2, 0, thickness), "Strap");
    final holes:Array<Feature> = [for (y in [0, length]) b.cylinderZ(hole / 2, -0.1, thickness + 0.1, 0,
      y)];
    return b.label(b.cutAll(strap, holes, ["Hole 1", "Hole 2"]), "Drilled strap");
  }
}

/** Foot adapter below a horizontal base rail. Central tapped foot bore and two recessed
 * slot screws avoid trying to tap the open extrusion slot for a vertical levelling stem. */
class TableFootPlate extends MachineComponent {
  public final width:Float;
  public final length:Float;
  public final thickness:Float;
  public function new(size:Float, final hardware:TSlotTableHardware, public final recess:Float) {
    width = size;
    length = 2 * size;
    thickness = hardware.footEngagement + 2;
    super('TABLE-FOOT-PLATE-$size-$thickness-${hardware.footThread}-${hardware.boltSize}-CB$recess',
      "Drilled and tapped base foot adapter",
      "steel",
      true);
    addFacet(ProcurementIntent(Make("CNC machining")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final plate = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, thickness), "Plate");
    final screw = hardware.screwSpec();
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    for (k => side in [-1, 1]) {
      tools.push(b.cylinderZ(screw.clearanceMedium / 2, -0.1, thickness + 0.1, 0, side * width / 2));
      labels.push('Slot screw ${k + 1}');
      tools.push(b.cylinderZ(screw.counterboreDiameter / 2, -0.1, recess, 0, side * width / 2));
      labels.push('Slot screw ${k + 1} counterbore');
    }
    final drilled = b.label(b.cutAll(plate, tools, labels), "Slot screws");
    return b.label(b.holes(drilled,
      materia.machine.component.MountingHoles.tapped([{x: 0, y: 0}], hardware.footThread, thickness, true, "foot")),
      "Foot bore");
  }
}

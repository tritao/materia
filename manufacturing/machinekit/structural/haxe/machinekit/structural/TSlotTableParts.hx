package machinekit.structural;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.threads.ThreadSpec;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Procurement;
import machinekit.component.ProcurementIntent;
import machinekit.structural.TSlotTable.TableTopMount;

/** Shared primitives for the generator; all sizes are mm. */
class TSlotTableParts {
  /** A bore on the Z axis with its thread on the wall, as a tool recorded in `b`. */
  public static function threadBore(b:DocumentBuilder, radius:Float, from:Float, to:Float, thread:ThreadSpec):Feature
    return b.thread(b.cylinderZ(radius, from, to), "cyl.side", thread, AxisMinimum);
}

/** Local X extends away from the leg, Z=0 touches the rail underside. */
class TableAngle extends MachineComponent {
  public final span:Float;
  public final thickness:Float;
  public final width:Float;
  public final hole:Float;
  public function new(span:Float, thickness:Float, width:Float, hole:Float) {
    super('TABLE-ANGLE-$span-$thickness-$width-D$hole', "Drilled table angle", "aluminium 6061", true);
    this.span = span;
    this.thickness = thickness;
    this.width = width;
    this.hole = hole;
    addFacet(new ProcurementIntent(Make("cutting and drilling")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var horizontal = b.label(b.boxBetween(0, span, -width / 2, width / 2, -thickness, 0), "Horizontal leg");
    var vertical = b.label(b.boxBetween(0, thickness, -width / 2, width / 2, -span, 0), "Vertical leg");
    var holes:Array<cadkit.parametric.Feature> = [
      b.cylinderZ(hole / 2, -thickness - 0.1, 0.1, span / 2, 0),
      b.cylinderAlong(new Vector(0, 0, -span / 2), Vector.X(), hole / 2, -0.1, thickness + 0.1)
    ];
    return b.label(b.cutAll(b.label(b.unionAll([horizontal, vertical]), "Angle"), holes, ["Bottom hole", "Side hole"]),
      "Drilled angle");
  }
}

/** An end-loaded plate nut occupies only the undercut, not the slot throat. */
class TableSlotNut extends MachineComponent {
  final hardware:TSlotTableHardware;
  public function new(hardware:TSlotTableHardware) {
    this.hardware = hardware;
    super('TABLE-SLOT-NUT-${hardware.boltSize}-${hardware.nutLength}x${hardware.nutWidth}x${hardware.nutThickness}',
      "End-loaded threaded slot plate nut",
      "steel",
      true);
    addFacet(new ProcurementIntent(Buy(null, null, null)));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var screw = hardware.screwSpec(),
      x = hardware.nutLength / 2,
      y = hardware.nutWidth / 2,
      top = hardware.nutThickness;
    var thread = machinekit.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
    return b.label(b.cutAll(b.label(b.boxBetween(-x, x, -y, y, 0, top), "Body"),
      [TSlotTableParts.threadBore(b, screw.diameter / 2, -0.1, top + 0.1, thread)], ["Thread"]), "Tapped nut");
  }
}

class TableTop extends MachineComponent {
  final width:Float;
  final depth:Float;
  final thickness:Float;
  final mounts:Array<TableTopMount>;
  public function new(width:Float, depth:Float, thickness:Float, mounts:Array<TableTopMount>) {
    this.width = width;
    this.depth = depth;
    this.thickness = thickness;
    this.mounts = [for (m in mounts) {
      x: m.x, y: m.y, clearance: m.clearance, counterbore: m.counterbore, depth: m.depth
    }];
    super(numberFor(width, depth, thickness, this.mounts),
      "Drilled steel table top",
      "steel",
      true);
    addFacet(new ProcurementIntent(Make("cutting and drilling")));
  }
  /** Its plate size when that is exact and short, else its geometry's identity: the plate and every drilled mount. */
  static function numberFor(width:Float, depth:Float, thickness:Float, mounts:Array<TableTopMount>):String {
    var sizes = [width, depth, thickness],
      readable = "TABLE-TOP-" + [for (size in sizes) machinekit.component.Dimension.format(size)].join("x");
    var exact = mounts.length == 0;
    for (size in sizes) if (Float.parse(machinekit.component.Dimension.format(size).trim()).unwrapOr(Float.NaN) != size)
      exact = false;
    if (exact && readable.byteLength() <= machinekit.component.PartNumberLint.MAX_LENGTH) return readable;
    return machinekit.component.PartNumbers.geometry("TABLE-TOP", "drilled",
      machinekit.component.PartNumbers.exactKey(sizes) + machinekit.component.PartNumbers.exactKey(mounts));
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var top = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, thickness), "Top");
    if (mounts.length == 0) return top;
    var tools:Array<Feature> = [], labels:Array<String> = [];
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
  final profile:TSlotExtrusion;
  final length:Float;
  final foot:Null<TSlotTableHardware>;
  public function new(profile:TSlotExtrusion, length:Float, ?foot:TSlotTableHardware) {
    this.profile = profile;
    this.length = length;
    this.foot = foot;
    super('TABLE-${profile.designation}-L$length' + (foot
      == null ? "" : '-TAP-${foot.footThread}-${foot.footEngagement}'),
      foot == null ? "Table extrusion" : "Table post with tapped foot bore",
      "aluminium 6061",
      true);
    // Stock extrusion cut to length; tapping the foot bore is a shop operation, not a part of its own.
    addFacet(new ProcurementIntent(Buy(null, null, null)));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return b.label(b.boxBetween(-profile.size / 2, profile.size / 2, -profile.height / 2,
      profile.height / 2, 0, length), "Envelope");
    var body = profile.record(b, length), hardware = foot;
    if (hardware == null) return body;
    var screw = hardware.footSpec();
    var thread = machinekit.standard.FastenerThreads.metric(screw.diameter, screw.pitch).mating();
    return b.label(b.cutAll(body, [TSlotTableParts.threadBore(b, screw.tapDrill / 2, -0.1, hardware.footEngagement + 2,
      thread)], ["Foot thread"]), "Tapped post");
  }
}

/** Rear strap: local Y joins the hole centres; Z points outward from the table. */
class TableRearBrace extends MachineComponent {
  final length:Float;
  final width:Float;
  final thickness:Float;
  final hole:Float;
  public function new(length:Float, width:Float, thickness:Float, hole:Float) {
    this.length = length;
    this.width = width;
    this.thickness = thickness;
    this.hole = hole;
    super('TABLE-REAR-BRACE-$length-$width-$thickness-D$hole', "Drilled rear diagonal strap", "steel", true);
    addFacet(new ProcurementIntent(Make("cutting and drilling")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var strap = b.label(b.boxBetween(-width / 2, width / 2, -width / 2, length + width / 2, 0, thickness), "Strap");
    var holes:Array<cadkit.parametric.Feature> = [for (y in [0, length]) b.cylinderZ(hole / 2, -0.1, thickness + 0.1, 0,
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
  public final recess:Float;
  final hardware:TSlotTableHardware;
  public function new(size:Float, hardware:TSlotTableHardware, recess:Float) {
    width = size;
    length = 2 * size;
    thickness = hardware.footEngagement + 2;
    this.hardware = hardware;
    this.recess = recess;
    super('TABLE-FOOT-PLATE-$size-$thickness-${hardware.footThread}-${hardware.boltSize}-CB$recess',
      "Drilled and tapped base foot adapter",
      "steel",
      true);
    addFacet(new ProcurementIntent(Make("CNC machining")));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var plate = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, thickness), "Plate");
    var screw = hardware.screwSpec(), tools:Array<Feature> = [], labels:Array<String> = [];
    for (k => side in [-1, 1]) {
      tools.push(b.cylinderZ(screw.clearanceMedium / 2, -0.1, thickness + 0.1, 0, side * width / 2));
      labels.push('Slot screw ${k + 1}');
      tools.push(b.cylinderZ(screw.counterboreDiameter / 2, -0.1, recess, 0, side * width / 2));
      labels.push('Slot screw ${k + 1} counterbore');
    }
    var drilled = b.label(b.cutAll(plate, tools, labels), "Slot screws");
    return b.label(b.holes(drilled,
      machinekit.component.MountingHoles.tapped([{x: 0, y: 0}], hardware.footThread, thickness, true, "foot")),
      "Foot bore");
  }
}

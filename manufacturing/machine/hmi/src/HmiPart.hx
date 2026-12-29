package materia.machine.hmi;

import CadKit;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.Shape;
import materia.cad.modeling.Footprint;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.PanelBoss;
import materia.machine.component.PanelMountFacet;
import materia.material.ValueBasis;

/** Parameters describing how an HMI part mounts to a panel. */
typedef HmiMountSpec = {
  cutout:Footprint,
  keepOut:Footprint,
  holes:Array<{x:Float, y:Float, diameter:Float}>,
  above:Float,
  behind:Float,
  body:Footprint,
  ?maxPanelThickness:Float,
  ?bosses:Array<PanelBoss>
}

/** Geometry of a rounded-corner block centred on `(x, y)` and extruded from `z0` to `z1`. */
typedef RoundedBlockSpec = {
  w:Float,
  h:Float,
  radius:Float,
  z0:Float,
  z1:Float,
  ?x:Float,
  ?y:Float
}

/**
 * A bought operator control for a panel. Unlike an assumed catalogue part its numbers may be a maker's drawing or a
 * measurement; the recipe's `basis` input says which, and travels in its designation and BOM line. Parts
 * are in their own frame: origin at the centre of the panel's front face, +z toward the operator.
 */
class HmiPart extends MachineComponent {
  /** How trustworthy the part's numbers are. */
  public final basis:ValueBasis;
  final stored:ComponentValues;

  function new(id:String,
      label:String, material:String, parameters:Array<ComponentParameter>, ?inputs:ComponentValues) {
    final v = ComponentRecipeSupport.resolve(parameters, inputs);
    if (v.get("material") == null) v.setToken("material", material);
    final tag = v.token("basis");
    super(ComponentRecipeSupport.designationFor(id, tag, v), label, v.token("material"), false, v);
    stored = v.copy();
    basis = switch tag {
      case "catalog":
        Catalog;
      case "stated":
        Stated;
      case "measured":
        Measured;
      case _:
        Assumed;
    };
  }

  /** The strong name of the one planar face of `shape` that looks toward the operator (+z); `what` names the part in the error. */
  public static function frontFace(shape:Shape, what:String):String {
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    var found:Null<String> = null;
    for (index in 0...names.length) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      final front = face.surfaceKind() == CadKit.SurfaceKind.Plane && face.faceNormal().get_z() > 0.99;
      face.close();
      if (front) {
        if (found != null) throw "The " + what + " has more than one front face";
        found = names[index];
      }
    }
    if (found == null) throw "The " + what + " has no front face";
    return found;
  }

  /** The provenance input every part declares. */
  public static function basisParameter(value:String =
    "assumed"):ComponentParameter return ComponentRecipeSupport.choice("basis",
    ["catalog", "stated", "assumed", "measured"],
    value);

  public function n(name:String):Float return parameterNumber(name);
  public function flag(name:String):Bool return stored.boolean(name);
  /** An integer input (a count). */
  public function count(name:String):Int return stored.integer(name);
  public function positive(names:Array<String>):Void {
    for (name in names) {
      if (!Math.isFinite(n(name))
        || n(name) <= 0) {
        throw designation + ": " + name + " must be finite and positive";
      }
    }
  }
  public function require(ok:Bool, message:String):Void {
    if (!ok) throw designation + ": " + message;
  }
  override public function hasGeometry():Bool return true;

  /**
   * The device as its separately finished bodies, the purchase first; null for a part that is one solid. The whole device's
   * `geometry` is these bodies fused, so there is one description of the shape.
   */
  public function bodies():Null<Array<DeviceBodySpec>> return null;

  /**
   * Inserts and screws that hold the part to its panel, with their origins in the part's frame (z = 0 at the panel's front
   * face). The panel assembly places them in its `fasteners` group.
   */
  public function hardware():Array<PanelHardware> return [];

  /** Joints between the bodies, each about the device's z axis: the encoder of a wheel (free), the shaft of a switch (detented). */
  public function joints():Array<DeviceJointSpec> return [];

  /** A cylinder of radius `r` up Z through (x, y), from z0 to z1. */
  public static function post(b:materia.cad.parametric.recording.DocumentBuilder, r:Float, z0:Float, z1:Float,
      x:Float = 0,
      y:Float = 0):materia.cad.parametric.Feature return b.cylinderAlong(Vector(x, y, 0), Vector.Z(), r, z0, z1);

  /** A tube of outer radius `r` and bore `bore` up Z, from z0 to z1. */
  public static function tube(b:materia.cad.parametric.recording.DocumentBuilder, r:Float, bore:Float, z0:Float,
      z1:Float):materia.cad.parametric.Feature
    return b.cutAll(post(b, r, z0, z1), [post(b, bore, z0 - 1, z1 + 1)], ["bore"]);

  /** A box `w` x `h` x `d` centred on (x, y), from z0. */
  public static function block(b:materia.cad.parametric.recording.DocumentBuilder, w:Float, h:Float, d:Float, x:Float,
      y:Float,
      z0:Float):materia.cad.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - h / 2, y + h / 2, z0,
    z0 + d);

  /** A rounded-corner block `spec.w` x `spec.h`, centred on (`spec.x`, `spec.y`), from `spec.z0` to `spec.z1`. */
  public static function roundedBlock(b:materia.cad.parametric.recording.DocumentBuilder,
      spec:RoundedBlockSpec):materia.cad.parametric.Feature
    return b.extrude(b.roundedRectangle(spec.w, spec.h, spec.radius,
      materia.cad.modeling.Plane(Vector(spec.x ?? 0, spec.y ?? 0, spec.z0), Vector.X(), Vector.Z())),
      spec.z1 - spec.z0);

  /** A device with bodies records them fused, one labelled step each. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final specs = bodies();
    if (specs == null) return null;
    final parts = [for (spec in specs) b.label(spec.record(b), spec.label)];
    return b.label(b.unionAll(parts), "Device");
  }

  /**
   * The device as an assembly of its bodies in the device's own frame, or null when it is one solid. The first body is the
   * purchase and carries the BOM line; the others are included in it. Each body takes a share of the declared mass by volume.
   */
  public function expand():Null<MachineAssembly> {
    final specs = bodies();
    if (specs == null) return null;
    final volumes:Array<Float> = [];
    final centres:Array<Vector> = [];
    var total = 0.0;
    for (spec in specs) {
      final solid = spec.solid();
      final physical = solid.massProperties();
      volumes.push(physical.volume);
      centres.push(physical.centerOfMass);
      total += physical.volume;
      solid.close();
    }
    final assembly = MachineAssembly();
    final type = componentType();
    if (type == null) throw "Expanded HMI bodies require a declared recipe";
    final definingKey = type.key(stored);
    for (i in 0...specs.length) {
      final spec = specs[i];
      final name = i == 0 ? designation : materia.machine.component.PartNumbers.geometry("HMI", spec.id, definingKey);
      assembly.addComponent(spec.id,
        DeviceBody(name,
        spec,
        this,
        i == 0,
        {massKg: n("massGrams") / 1000.0 * volumes[i] / total, centreOfMass: centres[i]}));
    }
    for (joint in joints()) {
      assembly.addMemberConnector(joint.parent, joint.id + "-fixed", AssemblyFrames.identity());
      assembly.addMemberConnector(joint.child, joint.id + "-turning", AssemblyFrames.identity());
      assembly.addMateOnAxis(joint.id,
        joint.kind,
        joint.parent,
        joint.id + "-fixed",
        joint.child,
        joint.id + "-turning",
        {axis: AssemblyVector(0, 0, 1), value: joint.defaultValue, limits: joint.limits});
    }
    return assembly;
  }

  public function dataSource():String return switch basis {
    case Catalog:
      "vendor-drawing";
    case Stated:
      "listing";
    case Measured:
      "measured";
    case _:
      "assumed";
  };

  /** States how the part is fixed to a panel (see PanelMountFacet), from the part's own numbers. */
  function mount(spec:HmiMountSpec):Void addFacet(PanelMountFacet({
    cutout: spec.cutout,
    keepOut: spec.keepOut,
    holes: spec.holes,
    above: spec.above,
    behind: spec.behind,
    body: spec.body,
    maxPanelThickness: spec.maxPanelThickness ?? 1e9,
    source: dataSource(),
    bosses: spec.bosses
  }));
}

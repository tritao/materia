package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentFamily;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingVariant;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** One functional part family; manufacturing variants own geometry and hardware. */
class OffsetGripperFinger extends MachineComponent {
  public final spec:OffsetFingerSpec;
  public final variant:ManufacturingVariant;
  static final familyCache = Once<ComponentFamily>();
  public static function variants():Array<ManufacturingVariant> return [
    ManufacturingVariant("cnc-aluminium",
      "cnc-milling",
      "aluminium 6061",
      "prototype",
      [],
      ["CAM and workholding", "tolerances and bolt preload", "stiffness and gripping-force derating"]),
    ManufacturingVariant("sls-pa12",
      "sls",
      "PA12 nylon",
      "prototype",
      [{
        partNumber: "CUSTOM-FINGER-COMPRESSION-SLEEVE-6-4.5-L4.5-F10X1",
        quantity: 2,
        material: "steel",
        description: "Steel flanged sleeve: OD6 ID4.5, total length4.5, flange OD10 thickness1 mm"
      }],
      [
        "supplier print tolerances and powder removal",
        "sleeve length/seat tolerances and preload",
        "creep and deflection/load test"
      ])
  ];
  static function lookup(id:String):ManufacturingVariant {
    for (v in variants()) {
      if (v.id == id) return v;
    }
    throw 'Unknown offset finger variant "$id"';
  }
  public function new(left:Bool = true, variantId:String = "cnc-aluminium") {
    final definition = lookup(variantId);
    super('OFFSET-FINGER-${left ? "L" : "R"}-$variantId',
      "Offset gripper finger, " + definition.process,
      definition.material);
    spec = OffsetFingerSpec(left);
    variant = definition;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.translation(spec.mountX, OffsetFingerSpec.MOUNT_Y, spec.mountZ));
    addConnector("contact",
      Mount,
      AssemblyFrames.translation(OffsetFingerSpec.CENTRE_X + (left ? -13 : 13), 40, OffsetFingerSpec.CENTRE_Z));
  }
  public static function family():ComponentFamily {
    return familyCache.get(() -> {
      final recipe = ComponentType("machinekit.robotics.offset-gripper-finger",
        [
          ComponentRecipeSupport.choice("side", ["left", "right"], "left"),
          ComponentRecipeSupport.choice("variant", ["cnc-aluminium", "sls-pa12"], "cnc-aluminium")
        ],
        v -> OffsetGripperFinger(v.token("side") == "left", v.token("variant")),
        true, {materialEditable: false})
        .numbered(v -> 'OFFSET-FINGER-${v.token("side") == "left" ? "L" : "R"}-${v.token("variant").toUpperCase()}')
        .procured(v -> Make(lookup(v.token("variant")).process));
      return ComponentFamily(recipe.id, OffsetFingerSpec.INTERFACE_ID, recipe, variants());
    });
  }
  override public function componentType():Null<ComponentType> return family().recipe;
  override public function values():ComponentValues return ComponentValues().setToken("side",
    spec.left ? "left" : "right").setToken("variant",
    variant.id);
  override public function setMaterial(material:String):Void {
    if (material != variant.material) throw "Select a manufacturing variant to change its material";
    super.setMaterial(material);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<Feature>
    return OffsetFingerGeometry.record(b, spec.left, variant.id);
  /** Owned sleeve solids; explicitly instantiate them in an assembly/BOM as hardware. */
  public function compressionSleeves():Array<Part> {
    if (variant.id != "sls-pa12") return [];
    final seat = OffsetFingerSpec.MOUNT_Y;
    return [for (x in spec.holes()) PartRecordings.evaluate(b -> {
      function along(radius:Float, y0:Float, y1:Float):Feature
        return b.cylinderAlong(Vector(x, 0, spec.mountZ), Vector.Y(), radius, y0, y1);
      final blank = b.unionAll([along(3, seat, seat + 3.5), along(5, seat + 3.5, seat + 4.5)]);
      b.cutAll(blank, [along(2.25, seat - 1, seat + 5.5)], ["Bore"]);
    })];
  }
}

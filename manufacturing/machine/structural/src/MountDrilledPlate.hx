package materia.machine.structural;

import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachinedPlate;
import std.thread.Once;

/** Machined host plate. Thin pads remain clearance-only; thick-host taps require
 * their explicit material/engagement policy, never a C45 insert assumption. */
class MountDrilledPlate extends MachinedPlate {
  static final recipe = Once<ComponentType>();
  final drilling:Array<materia.casting.InsertHole>;
  final partId:String;
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 100),
    P.length("depth", 500),
    P.length("height", 12),
    P.text("holes", InsertHoles.fromNeutral([])),
    P.text("hostMaterial", "steel"),
    P.text("partId", "")
  ];
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(inputs(), overrides, false);
    super(null, "clearance-drilled host pad", v.number("width"), v.number("depth"), v.number("height"));
    partId = v.token("partId");
    drilling = InsertHoles.records(v.token("holes"));
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    setMaterial(v.token("hostMaterial"));
    for (h in drilling) {
      if (h.thread != null) MountHostThreads.validate(h, v.token("hostMaterial"), height);
      materia.casting.InsertStages.validateServiceHole(h,
        {x: -width / 2, y: -depth / 2, z: 0.0, width: width, depth: depth, height: height});
    }
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.mount-drilled-plate",
      inputs(),
      v -> MountDrilledPlate(v),
      false,
      {materialEditable: false}).numbered(v -> v.token("partId") != "" ? 'HOST-PAD-${v.token("partId").toUpperCase()}'
      : 'HOST-PAD-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}-${materia.material.MaterialLibrary.fromSpec(v.token("hostMaterial")).toUpperCase()}')
      .procured(_ -> Make("CNC machining")));
  }
  public function holes():Array<materia.casting.InsertHole> return InsertHoles.records(InsertHoles.fromNeutral(drilling));
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("width",
    width).setNumber("depth",
    depth).setNumber("height",
    height).setToken("holes",
    InsertHoles.fromNeutral(drilling)).setToken("hostMaterial",
    materialSpec()).setToken("partId",
    partId);
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final plate = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate");
    return InsertHoles.recordDrilled(b, plate, drilling, width, depth, height);
  }
}

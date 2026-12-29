package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineIo;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** Assumed catalogue-class lifting dust shoe. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class DustShoe extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("diameter", 180),
    P.length("spindleClearance", 130),
    P.length("height", 30),
    P.length("brushLength", 60),
    P.length("hoseDiameter", 100),
    P.length("hoseOffset", 130),
    P.length("hoseRise", 40),
    P.quantity("hoseAngle", 0, "rad"),
    P.length("liftStroke", 120),
    P.length("liftBore", 25)
  ];
  public function new(?v:ComponentValues) {
    super("dust-shoe", "lifting dust shoe", "aluminium 6061", inputs(), v);
    positive([
      "diameter",
      "spindleClearance",
      "height",
      "brushLength",
      "hoseDiameter",
      "hoseOffset",
      "hoseRise",
      "liftStroke",
      "liftBore"
    ]);
    require(n("hoseDiameter") > 6, "hose wall consumes bore");
    require(n("spindleClearance") < n("diameter"), "spindle opening exceeds shoe");
    addConnector("mount", Mount, F.axial(0, 0, n("height")));
    require(Math.isFinite(n("hoseAngle")), "hose angle must be finite");
    addConnector("hose",
      Mount,
      F.axial(n("hoseOffset") * Math.cos(n("hoseAngle")),
      n("hoseOffset") * Math.sin(n("hoseAngle")),
      n("height") + n("hoseRise")));
    addConnector("lift", Axis, F.axial(0, 0, n("height")));
    require(n("hoseOffset") - n("hoseDiameter") / 2 >= n("spindleClearance") / 2 + 3
      && n("hoseOffset") < n("diameter") / 2 + n("hoseDiameter") / 2,
      "hose must clear spindle and overlap shoe ring");
    liftCylinder();
    addPort({name: "lift_air", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.dust-shoe", inputs(), v -> DustShoe(v))
      .numbered(_ -> "ROUTER-DUST-SHOE").procured(_ -> Buy(null, null, null)).requiringInputs([
        "spindleClearance",
        "hoseDiameter"
      ], ["liftStroke"], []));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /**
   * The shoe's ring with its hose neck, and the brush skirt below it as a thin ring of bristles. Envelope detail is
   * the solid ring the brush sweeps, which also sets the mass.
   */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return envelope(b);
    final outer = n("diameter") / 2;
    final inner = n("spindleClearance") / 2;
    final skirt = Math.min(6.0, 0.5 * (outer - inner));
    final bottom = -n("brushLength") - 0.1;
    final gap = Outline(inner - 0.1, bottom).line(outer - skirt, bottom).line(outer - skirt, 0).line(inner - 0.1, 0)
      .close().turned(b);
    return b.label(b.cutAll(envelope(b), [gap], ["Brush gap"]), "Shoe and brush");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(envelope);

  function envelope(b:DocumentBuilder):Feature {
    final low = -n("brushLength");
    final high = n("height");
    final hose = n("hoseDiameter") / 2;
    final hoseLow = high / 2;
    final hoseHigh = high + n("hoseRise");
    final hoseX = n("hoseOffset") * Math.cos(n("hoseAngle"));
    final hoseY = n("hoseOffset") * Math.sin(n("hoseAngle"));
    final ring = b.cutAll(b.label(b.cylinderZ(n("diameter") / 2, low, high), "Shoe brush envelope"),
      [b.cylinderZ(n("spindleClearance") / 2, low - 1, high + 1)], ["Spindle clearance"]);
    final neck = b.cutAll(b.label(b.cylinderZ(hose, hoseLow, hoseHigh, hoseX, hoseY), "Hose neck"),
      [b.cylinderZ(hose - 3, hoseLow - 1, hoseHigh + 1, hoseX, hoseY)], ["Hose bore"]);
    return b.label(b.unionAll([b.label(ring, "Shoe ring"), b.label(neck, "Hose tube")]), "Shoe");
  }
  public function liftCylinder():materia.machine.fluid.pneumatic.PneumaticCylinder return materia.machine
    .fluid.pneumatic.PneumaticCylinder("ISO6432",
    n("liftBore"),
    n("liftStroke"),
    200);
  public function liftedFrame():materia.assembly.AssemblyRecord.AssemblyFrame return F.translation(0,
    0,
    n("liftStroke"));
  override public function io():MachineIo return {inputs: ["raised", "lowered"], outputs: ["lift"], analogOutputs: []};

}

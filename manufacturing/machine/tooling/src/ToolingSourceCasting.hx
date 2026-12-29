package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingToolingInput;
import std.thread.Once;

/** A detached casting source, with one strict neutral encoding and exact cavities. */
class ToolingSourceCasting extends MachineComponent {
  static final recipe = Once<ComponentType>();

  static function parameters():Array<ComponentParameter> return [ComponentParameter("source", Text, Unset)];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.tooling.source-casting",
      parameters(),
      v -> ToolingSourceCasting(v),
      false, {
        materialEditable: false,
        metadataInputs: ComponentValues().setToken("source",
          ToolingCodec.encodeInput({
            id: "recipe-unit-sample",
            revision: 1,
            lengthUnit: materia.tooling.ToolingEnums.ToolingLengthUnit.Millimetres,
            datumScheme: null,
            interfaces: [],
            interfaceContext: null,
            postCureInserts: [],
            liftingPoints: [],
            envelope: [{
              id: "body",
              height: 1,
              pose: F.identity(),
              profile: [{x: -0.5, y: -0.5}, {x: 0.5, y: -0.5}, {x: 0.5, y: 0.5}, {x: -0.5, y: 0.5}]
            }],
            features: [],
            inserts: []
          }))
      }).numbered(v -> 'CASTING-${ToolingCodec.decodeInput(v.token("source")).id.toUpperCase()}')
      .procured(_ -> Make("casting")));
  }

  public static function fromInput(input:CastingToolingInput):ToolingSourceCasting return ToolingSourceCasting(ComponentValues()
    .setToken("source",
    ToolingCodec.encodeInput(input)));

  public function new(values:ComponentValues) {
    final v = P.resolve(parameters(), values);
    final input = ToolingCodec.decodeInput(v.token("source"));
    v.setToken("source", ToolingCodec.encodeInput(input));
    final fp = ToolingCodec.inputFingerprint(input);
    super("CASTING-" + fp.slice(fp.startIndex(), fp.utf8Bytes().textIndex(16)),
      "Casting from neutral source geometry",
      "mineral cast",
      false,
      v);
    addConnector("mount", Mount, F.identity());
  }

  public function input():CastingToolingInput return ToolingCodec.decodeInput(parameterToken("source"));

  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function setMaterial(spec:String):Void {
    if (spec != "mineral cast") throw "Source casting requires mineral cast";
    super.setMaterial(spec);
  }

  /** The source casting as recorded steps, as a `MineralCasting` records: its envelope, one cavity per feature, and its bolted anchors. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final source = input();
    materia.machine.structural.CastingFeatureTypes.register();
    final body = b.label(b.addFeature(materia.machine.structural.CastingFeatureTypes.CastingBodyFeature(source.envelope,
      source.features)), "Envelope");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (f in source.features) {
      tools.push(b.addFeature(materia.machine.structural.CastingFeatureTypes.CastingCavityFeature(body, f.id)));
      labels.push((f.kind:String) + ": " + f.id);
    }
    final embedded:Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors> = [];
    for (insert in source.inserts) {
      if (insert.anchorage is Bolted(_, _)) {
        embedded.push({
          owner: insert.id,
          pose: insert.pose,
          spec: {
            body: insert.body,
            holes: insert.holes,
            origin: insert.origin,
            anchorage: insert.anchorage,
            interfaces: insert.interfaces
          }
        });
      }
    }
    if (embedded.length > 0) {
      tools.push(b.addFeature(materia.machine.structural.CastingFeatureTypes.CastingAnchorsFeature(embedded)));
      labels.push("embedded anchors");
    }
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Cavities");
  }
}

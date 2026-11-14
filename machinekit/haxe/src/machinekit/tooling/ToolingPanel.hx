package machinekit.tooling;

import machinekit.component.MachineComponent;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelPlan;
import materia.tooling.panel.PanelPlan.PanelOperationKind;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelJoints;
import materia.casting.CastingProfileGeometry;

/** Rebuildable exact panel; material is an explicit CAD/BOM material selection. */
class ToolingPanel extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  final panelPlan:PanelPlan;
  static function parameters():Array<machinekit.component.ComponentParameter> return [P.text(
    "plan",
    PanelCodec.encode(PanelJoints.blank("panel", 100, 100, PanelJoints.stock()))
  )];
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.tooling.panel", parameters(), v -> new ToolingPanel(v), false, true)
      .numbered(v -> 'TOOL-PANEL-${PanelCodec.decode(v.token("plan")).id.toUpperCase()}'
        + (v.token("material") == "birch plywood" ? "" : "-" + materia.project.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()))
      .procured(_ -> Make("CNC routing")));
  }
  public static function fromPlan(plan:PanelPlan,
    material:String = "birch plywood"):ToolingPanel return new ToolingPanel(new ComponentValues().setToken(
      "plan",
      PanelCodec.encode(plan)
    ).setToken(
      "material",
      material
    ));
  public function new(?input:ComponentValues) {
    var v = P.resolve(parameters(), input), p = PanelCodec.decode(v.token("plan"));
    v.setToken("plan", PanelCodec.encode(p));
    super(
      machinekit.component.PartNumbers.bounded("PANEL-" + p.id + "-" + PanelCodec.fingerprint(p).substr(0, 12)),
      "Tooling panel " + p.id,
      v.get("material") == null ? "birch plywood" : v.token("material"),
      false,
      v
    );
    panelPlan = p;
    addConnector("mount", Mount, F.identity());
    addConnector("top", Mount, F.axial(0, 0, p.stock.measuredThickness));
    for (op in p.operations) if (op.kind != OutsideProfile) {
      var b = CastingProfileGeometry.bounds(op.contour), positive = op.side == MachiningSide.PositiveZ;
      addConnector(
        "cut-" + op.id,
        Mount,
        F.alongY(
          b.x + b.width / 2,
          b.y + b.height / 2,
          positive ? p.stock.measuredThickness : 0,
          0,
          0,
          positive ? 1 : -1
        )
      );
    }
  }
  public function plan():PanelPlan return PanelCodec.copy(panelPlan);
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var t = panelPlan.stock.measuredThickness, outer = panelPlan.operations.filter(o -> o.kind == OutsideProfile)[0];
    var body = b.label(PanelCad.recordPrism(b, outer, 0, t), "Panel");
    var tools:Array<cadkit.parametric.Feature> = [], labels:Array<String> = [];
    for (op in panelPlan.operations) if (op.kind != OutsideProfile) {
      var z0 = op.through ? -1e-5 : (op.side == MachiningSide.PositiveZ ? t - op.depth : -1e-5);
      var z1 = op.through ? t + 1e-5 : (op.side == MachiningSide.PositiveZ ? t + 1e-5 : op.depth);
      tools.push(PanelCad.recordPrism(b, op, z0, z1));
      labels.push(op.id);
    }
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Machined panel");
  }
}

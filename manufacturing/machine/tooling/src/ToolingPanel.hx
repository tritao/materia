package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingProfileGeometry;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelPlan;
import materia.tooling.panel.PanelPlan.PanelOperationKind;
import std.thread.Once;

/** Rebuildable exact panel; material is an explicit CAD/BOM material selection. */
class ToolingPanel extends MachineComponent {
  static final recipe = Once<ComponentType>();
  final panelPlan:PanelPlan;
  static function parameters():Array<materia.machine.component.ComponentParameter> return [P.text("plan",
    PanelCodec.encode(PanelJoints.blank("panel", 100, 100, PanelJoints.stock())))];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.tooling.panel", parameters(), v -> ToolingPanel(v), false,
      {materialInDesignation: true})
      .numbered(v -> 'TOOL-PANEL-${PanelCodec.decode(v.token("plan")).id.toUpperCase()}'
      + (v.token("material") == "birch plywood"
      ? "" : "-" + materia.material.MaterialLibrary.fromSpec(v.token("material")).toUpperCase()))
      .procured(_ -> Make("CNC routing")));
  }
  public static function fromPlan(plan:PanelPlan,
      material:String = "birch plywood"):ToolingPanel return ToolingPanel(ComponentValues().setToken("plan",
    PanelCodec.encode(plan)).setToken("material",
    material));
  public function new(?input:ComponentValues) {
    final v = P.resolve(parameters(), input);
    final p = PanelCodec.decode(v.token("plan"));
    v.setToken("plan", PanelCodec.encode(p));
    final fp = PanelCodec.fingerprint(p);
    super(materia.machine.component.PartNumbers.bounded("PANEL-" + p.id + "-"
      + fp.slice(fp.startIndex(), fp.utf8Bytes().textIndex(12))),
      "Tooling panel " + p.id,
      v.get("material") == null ? "birch plywood" : v.token("material"),
      false,
      v);
    panelPlan = p;
    addConnector("mount", Mount, F.identity());
    addConnector("top", Mount, F.axial(0, 0, p.stock.measuredThickness));
    for (op in p.operations) {
      if (op.kind != OutsideProfile) {
        final b = CastingProfileGeometry.bounds(op.contour);
        final positive = op.side == MachiningSide.PositiveZ;
        addConnector("cut-" + op.id,
          Mount,
          F.alongY(b.x + b.width / 2,
          b.y + b.height / 2,
          positive ? p.stock.measuredThickness : 0,
          0,
          0,
          positive ? 1 : -1));
      }
    }
  }
  public function plan():PanelPlan return PanelCodec.copy(panelPlan);
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final t = panelPlan.stock.measuredThickness;
    final outer = panelPlan.operations.filter(o -> o.kind == OutsideProfile)[0];
    final body = b.label(PanelCad.recordPrism(b, outer, 0, t), "Panel");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (op in panelPlan.operations) {
      if (op.kind != OutsideProfile) {
        final z0 = if (op.through) -1e-5 else if (op.side == MachiningSide.PositiveZ) t - op.depth else -1e-5;
        final z1 = if (op.through) t + 1e-5 else if (op.side == MachiningSide.PositiveZ) t + 1e-5 else op.depth;
        tools.push(PanelCad.recordPrism(b, op, z0, z1));
        labels.push(op.id);
      }
    }
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Machined panel");
  }
}

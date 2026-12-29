import StubScene.StubItem;
import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ViewportSectionState;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.cad.ui.MechanicalDrawingSession;
import materia.cad.ui.SectionPlaneTool;
import materia.project.scene.SceneObjectData;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.spatial.Vec3;

/** The section gizmo: placing, dragging, typing, and the drawing entry it writes, on a box and on an assembly. */
class SectionPlaneTests {
  public static function run(check:(Bool, String) -> Void):Void {
    gizmo(check);
    drawing(check);
    assembly(check);
  }

  static function close(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-3;

  /** A 100 x 60 x 40 mm box standing on the origin. */
  static function box():StubScene {
    final scene = StubScene();
    final data = SceneObjectData();
    data.id = "box";
    data.z = 0.02;
    data.width = 0.1;
    data.height = 0.06;
    data.depth = 0.04;
    scene.shownItems = [StubItem(data)];
    return scene;
  }

  static function type(tool:SectionPlaneTool, keys:Array<UiKey>):Void {
    for (key in keys) _ = tool.key(key, UiModifier.empty());
  }

  static function gizmo(check:(Bool, String) -> Void):Void {
    final scene = box();
    final tool = SectionPlaneTool.of(scene);
    final state = ViewportSectionState.of(scene);
    check(tool.toggle() && state.sectionActive, "toggled on");
    check(ActiveViewportTool.of(scene).activeId() == tool.id(), "the gizmo has the pointer");
    check(close(state.originM[2], 0.02) && close(state.normal[2], 1.0), "XY through the middle");

    // A ray along -X at height z meets the plane's Z axis at that height.
    function at(z:Float):Vec3 return Vec3(1.0, 0.0, z);
    final look = Vec3(-1.0, 0.0, 0.0);
    check(tool.beginDrag(at(0.05), look), "grabbed");
    check(tool.drag(at(0.042), look, 1e-4) && close(state.offsetMm, -8.0), "moves by the drag, not to the pointer");
    check(tool.drag(at(0.0401), look, 0.002) && close(state.offsetMm, 20.0) == false, "free of the corners");
    check(tool.drag(Vec3(1.0, 0.03, 0.04), look, 0.002) && close(state.offsetMm, 20.0), "flush with the top");
    tool.cancelDrag();
    check(close(state.offsetMm, 0.0) && !tool.dragging, "a cancelled drag goes back");

    type(tool, [UiKey.Value1, UiKey.Value5, UiKey.M, UiKey.M, UiKey.Enter]);
    check(close(state.offsetMm, 15.0), "15mm");
    type(tool, [UiKey.Minus, UiKey.Value8, UiKey.Enter]);
    check(close(state.offsetMm, -8.0), "-8");
    check(!tool.key(UiKey.K, UiModifier.empty()), "K is left to X-ray");
    _ = state.toggleXray();
    check(tool.isActive(), "X-ray leaves the gizmo out");

    check(tool.dropPrincipal(1) && close(state.normal[1], -1.0) && state.offsetMm == 0.0, "XZ");
    check(tool.dropPrincipal(0) && close(state.normal[0], 1.0), "YZ");
    check(tool.dropPrincipal(2) && close(state.normal[2], 1.0), "XY");

    type(tool, [UiKey.Enter]);
    check(!tool.engaged && state.sectionActive, "Enter keeps the cut");
    tool.engage();
    type(tool, [UiKey.Escape]);
    check(!tool.engaged && !state.sectionActive, "Esc removes it");
  }

  static function drawing(check:(Bool, String) -> Void):Void {
    final scene = box();
    final tool = SectionPlaneTool.of(scene);
    final state = ViewportSectionState.of(scene);
    check(SectionPlaneTool.toDrawingSectionViewInput(state).isErr(), "no section, no view");

    _ = tool.dropPrincipal(2);
    _ = tool.applyOffsetText("5");
    switch SectionPlaneTool.toDrawingSectionViewInput(state) {
      case Ok(input):
        check(input.sourceView == "Front", "a level cut shows edge-on in Front");
        check(close(input.y1, 25.0) && close(input.y2, 25.0), "at the clip plane's height");
        check(close(Math.min(input.x1, input.x2), -50.0) && close(Math.max(input.x1, input.x2), 50.0), "across");
        check(close(input.lookX, 0.0) && close(input.lookY, -1.0), "looking at what stays below");
        check(input.header.labels[0] == "A", "labelled A");
      case Err(reason):
        check(false, reason);
    }
    tool.flip();
    switch SectionPlaneTool.toDrawingSectionViewInput(state) {
      case Ok(input): check(close(input.lookY, 1.0) && close(input.y1, 25.0), "flipped arrows, same line");
      case Err(reason): check(false, reason);
    }

    _ = tool.dropPrincipal(0);
    _ = tool.applyOffsetText("-12");
    switch SectionPlaneTool.toDrawingSectionViewInput(state) {
      case Ok(input):
        check(input.sourceView == "Front" && close(input.x1, -12.0) && close(input.x2, -12.0), "X cut in Front");
        check(close(input.lookX, -1.0), "looking toward -X");
      case Err(reason): check(false, reason);
    }

    check(state.enableOnPlane([0.0, 0.0, 0.0], [1.0, 1.0, 1.0]), "an oblique plane");
    switch SectionPlaneTool.toDrawingSectionViewInput(state) {
      case Ok(input): check(input.sourceView == "", "no orthographic view sees it edge-on, so no cutting line");
      case Err(reason): check(false, reason);
    }
  }

  static function assembly(check:(Bool, String) -> Void):Void {
    final session = InContextEditTests.open();
    defer session.dispose();
    final records = BlueprintScene.prepare(session, 1).records;
    final scene = StubScene();
    scene.shownItems = [for (record in records) StubItem(record)];
    final bounds = SectionPlaneTool.sceneBounds(scene) ?? throw "no bounds";
    final tool = SectionPlaneTool.of(scene);
    final state = ViewportSectionState.of(scene);
    check(tool.toggle(), "on");
    final middle = (bounds[2] + bounds[5]) / 2;
    check(close(state.originM[0], (bounds[0] + bounds[3]) / 2) && close(state.originM[2], middle),
      "centred on the assembly");
    check(state.setOffsetMm(3.0) && close(state.planePointM().z, middle + 0.003), "slides");
    tool.flip();
    switch SectionPlaneTool.toDrawingSectionViewInput(state) {
      case Ok(input):
        check(input.sourceView == "Front" && close(input.y1, (middle + 0.003) * 1000.0), "the assembly's cut line");
        check(close(input.lookY, 1.0), "flipped");
        check(input.x2 - input.x1 != 0.0, "a line with length");
        final drawings = MechanicalDrawingSession();
        defer drawings.dispose();
        check(drawings.addLiveSectionView(input).isOk() && drawings.addLiveSectionView(input).isOk(), "authored");
        check(drawings.sectionViews.length == 1 && drawings.includeSection && drawings.sectionAxis == 2,
          "one authored section, however often it is made");
        check(drawings.toHxon().contains("section_view"), "saved with the drawing");
        switch drawings.compose(scene, session) {
          case Ok(sheet): check(sheet.viewportById("Section A-A") != null, "the cut view is on the sheet");
          case Err(reason): check(false, reason);
        }
      case Err(reason): check(false, reason);
    }
    tool.off();
    check(!state.sectionActive && ActiveViewportTool.of(scene).activeId() == null, "off");
  }
}

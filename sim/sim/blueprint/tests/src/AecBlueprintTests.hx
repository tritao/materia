import app.core.testing.ContextView;
import app.core.testing.TestFonts;
import app.core.testing.UiQuery;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import materia.arch.AecComponentRegistry;
import materia.building.extension.AecDeliveryExtension;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.extension.MechanicalBlueprintsExtension;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintInspectorPanel;
import std.expression.Value;

/** All seven ADR-006 AEC descriptors in `BlueprintAssemblySession` and `BlueprintInspectorPanel`. */
class AecBlueprintTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("AecBlueprintTests failed: " + message);
  }

  /** The extensions whose component blueprints these tests use. */
  public static function blueprintCatalog():ExtensionCatalog return ExtensionCatalog.empty()
    .withAll([AecDeliveryExtension(), MechanicalBlueprintsExtension()]);

  static function testAllSevenAecBlueprints():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    final ids = BlueprintAssemblySession.registerBuiltinBlueprints(registry, blueprintCatalog()).unwrap();
    final allAecDescriptors = AecComponentRegistry.descriptors().concat([KitchenCabinetBlueprint.descriptor()]);
    for (desc in allAecDescriptors) {
      check(registry.has(desc.id), 'builtin blueprint registry contains ${desc.id}');
      check(ids.contains(desc.id), 'registerBuiltinBlueprints lists ${desc.id}');
    }
    check(registry.has(ServoBlueprint.ID), "builtin blueprint registry still includes mechanical blueprints");

    final session = BlueprintAssemblySession();
    defer session.dispose();
    final initialSource = 'assembly "AEC Kit Sandbox" {\n  length_unit = "mm"\n}\n';
    session.open(initialSource, registry).unwrap();

    final available = BlueprintInspectorPanel.availableComponents(session);
    for (desc in allAecDescriptors) {
      check(available.exists(d -> d.id == desc.id), 'BlueprintInspectorPanel exposes ${desc.id}');
    }

    final ui = UiContext(null, TestFonts.host());
    final frame = LayoutFrame(420, 1600);

    var index = 0;
    var serviceFrameOccId = "";
    for (desc in allAecDescriptors) {
      final host = BlueprintAssemblySession.defaultHostInputs(desc);
      final opts = InsertComponentOptions(id: 'aec_$index', x: index * 3000.0, host:);
      final occId = session.insertComponent(desc.id, desc.label, opts).unwrap();
      if (desc.id == materia.arch.ServiceFrameBlueprint.ID) serviceFrameOccId = occId;
      final occ = session.occurrence(occId);
      check(occ != null && occ.componentId == desc.id, 'inserted ${desc.id} as #$occId');
      final params = session.inspect(occId).unwrap();
      check(params.length > 0, '${desc.id} exposes editable parameters in BlueprintAssemblySession');
      final panelTree = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.build(session, occId, ctx)), frame);
      check(UiQuery.find(panelTree, desc.label) != null, 'BlueprintInspectorPanel renders ${desc.label}');
      index++;
    }

    // Verify overview renders Component Library with all 7 AEC components available
    final overviewTree = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(session, ctx)),
      frame);
    check(UiQuery.find(overviewTree, "Component Library") != null,
      "BlueprintInspectorPanel overview renders Component Library");

    // Verify editing a parameter on the recursive ServiceFrameBlueprint succeeds live
    check(serviceFrameOccId != "", "ServiceFrameBlueprint occurrence was inserted");
    session.setInput(serviceFrameOccId, "width", Value.Number(2600.0, "length")).unwrap();
    final widthState = session.inspectParam(serviceFrameOccId, "width").unwrap();
    check(BlueprintInspectorPanel.formatValue(widthState.value) == "2600 mm",
      "live parameter edit updates ServiceFrame width in BlueprintAssemblySession");
  }

  public static function run():Void {
    testAllSevenAecBlueprints();
  }
}

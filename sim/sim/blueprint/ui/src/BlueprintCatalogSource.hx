package materia.sim.blueprint.ui;

import app.core.ui.CatalogBrowser.CatalogBrowserWidgets;
import app.core.ui.CatalogBrowser.CatalogSource;
import app.core.ui.EditorStyles;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import std.Observable;

/** Retained search and selection state for the ADR-006 blueprint components catalog source. */
class BlueprintCatalogState implements Observable {
  public var query:String = "";
  public var selectedId:String = "";
  public var error:Null<String> = null;

  public function new() {}
}

/**
 * `CatalogSource` exposing registered ADR-006 blueprint components inside the generic `CatalogBrowser`
 * whenever a blueprint assembly document is open.
 */
class BlueprintCatalogSource implements CatalogSource {
  public final state = BlueprintCatalogState();

  public function new(final host:WorkbenchHost) {}

  function blueprint():Null<BlueprintAssemblySession>
    return host.documentSession.extensions.get(BlueprintAssemblySession.DOC_KEY);

  public function id():String return "components";

  public function title():String return "Blueprint components";

  public function isAvailable():Bool return blueprint() != null;

  public function build(_context:BuildContext):View {
    final tokens = host.themeTokens();
    final rows:Array<Keyed> = [Keyed("heading", EditorStyles.sectionHeading("BLUEPRINT COMPONENTS", tokens))];
    final session = blueprint();
    if (session == null) {
      rows.push(Keyed("empty",
        CatalogBrowserWidgets.note("Open a blueprint assembly to browse components.", tokens.textSecondary)));
      return ScrollView(Column(rows, CatalogBrowserWidgets.panelStyle()), EditorStyles.fillStyle());
    }
    rows.push(Keyed("search", CatalogBrowserWidgets.searchField(state.query, value -> {
      state.query = value;
      state.error = null;
      host.invalidateView();
    }, "Search components…")));
    final q = state.query.trim().toLowerCase();
    final found = [
      for (desc in session.availableComponents())
        if (q == "" || desc.id.toLowerCase().contains(q) || desc.label.toLowerCase().contains(q))
        desc
    ];
    rows.push(Keyed("count", Text(CatalogBrowserWidgets.counted(found.length, "component"))));
    if (found.length == 0) {
      rows.push(Keyed("empty", CatalogBrowserWidgets.note("No matching components.", tokens.textSecondary)));
    } else {
      final results:Array<Keyed> = [];
      for (desc in found) {
        final cid = desc.id;
        final label = desc.label != "" ? desc.label + " · " + cid : cid;
        results.push(Keyed(cid, CatalogBrowserWidgets.actionButton(label, () -> {
          state.selectedId = cid;
          state.error = null;
          host.invalidateView();
        }, true, ButtonVariant.Secondary, state.selectedId == cid)));
      }
      rows.push(Keyed("results:" + state.query, CatalogBrowserWidgets.resultsList(results)));
    }
    final active = found.find(d -> d.id == state.selectedId) ?? (if (found.length > 0) found[0] else null);
    if (active != null) {
      final detail = active.label + "\nID: " + active.id
        + (active.version != "" ? "\nVersion: " + active.version : "");
      rows.push(Keyed("detail", CatalogBrowserWidgets.note(detail, tokens.textSecondary)));
      final disabledReason = host.isDocumentBlocked() ? "Wait for the current file operation to finish." : null;
      rows.push(Keyed("insert", CatalogBrowserWidgets.guardedButton("Insert component", () -> {
        state.error = null;
        final hostInputs = BlueprintAssemblySession.defaultHostInputs(active);
        switch session.insertComponent(active.id, active.label != "" ? active.label : active.id,
          hostInputs != null ? InsertComponentOptions(host: hostInputs) : null) {
          case Ok(_):
            host.invalidateView();
          case Err(reason):
            state.error = reason;
            host.invalidateView();
        }
      }, disabledReason, ButtonVariant.Primary)));
    }
    final err = state.error;
    if (err != null) rows.push(Keyed("error", CatalogBrowserWidgets.note(err, tokens.danger)));
    return ScrollView(Column(rows, CatalogBrowserWidgets.panelStyle()), EditorStyles.fillStyle());
  }
}

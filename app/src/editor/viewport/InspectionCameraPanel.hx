package app.editor.viewport;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import app.ui.EditorPerspectiveViewport;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import simkit.runtime.ProjectKinematicPreview;
import std.Disposable;
import std.Observable;

/** One independent presentation cursor, hosted either in a dock or a picture-in-picture layer. */
class InspectionCameraPanel implements Observable implements Disposable {
  /** The nearest and farthest the view zooms, as the viewport's distance scale. */
  static inline final NEAREST = 0.2;
  static inline final FARTHEST = 8.0;
  static inline final ZOOM_STEP = 1.4;
  /** The docked picture is at least this high; a dock without the room scrolls. */
  static inline final PICTURE_MINIMUM = 160.0;
  public private(set) var overlay = false;
  var viewport:Null<EditorPerspectiveViewport>;
  var generation = -1;
  var zoom = 1.0;
  var simulationRevision = -1;
  var simulationActive = false;
  var shownPreview:Null<ProjectKinematicPreview> = null;
  @:unobservable var zoomInId:Null<NodeId> = null;
  @:unobservable var zoomOutId:Null<NodeId> = null;
  public function new() {}
  public function showDocked():Void setOverlay(false);
  function setOverlay(value:Bool):Void {
    if (overlay == value) return;
    overlay = value;
  }
  public function advancePresentation(seconds:Float):Bool return viewport != null
    && viewport.advancePresentation(seconds);
  public function preparePresentationFrame():Void {
    viewport?.preparePresentationFrame();
  }
  public function dispose():Void {
    viewport?.dispose();
    viewport = null;
    shownPreview = null;
    simulationRevision = -1;
    zoom = 1;
  }
  /** Synchronize the live renderer before checking retained UI dependencies. Builds only describe controls. */
  public function update(app:ReferenceEditorApp):Void {
    if (generation != app.session.generation) {
      dispose();
      generation = app.session.generation;
    }
    final presentation = app.session.presentation;
    if (presentation == null || app.hostContext == null) return;
    var viewport = this.viewport;
    if (viewport == null) {
      viewport = EditorPerspectiveViewport("inspection-camera-view", app.scene, app.hostContext,
        accessibleName: "Inspection camera GPU view", plugins: app.plugins);
      viewport.setPlacementOptions(false, 0, false);
      viewport.setSimulationOverlays(false);
      viewport.setCosmeticThreads(false);
      viewport.onInspectionZoom = next -> {
        zoom = next;
        keepZoomFocus(app);
        app.invalidateView();
      };
      this.viewport = viewport;
    }
    viewport.setPresentation(presentation,
      app.session.projectAssemblyDefinition,
      app.session.presentationCenters(),
      app.session.assemblyUnitMetres(),
      true);
    viewport.solvePresentationJoints = app.session.presentationJointPoses;
    viewport.presentationGeometryFingerprint = app.session.presentationGeometryFingerprint;
    final frame = app.currentFramePresentation();
    // A geometry preview poses the parts as a simulation does, here as in the main viewport.
    final preview = app.kinematicPreview;
    final active = app.simulation.isActive() || preview != null;
    final revision = frame?.revision ?? 0;
    if (simulationRevision != revision || simulationActive != active || shownPreview != preview) {
      viewport.setSimulationState(active, frame?.environment ?? [], revision);
      simulationRevision = revision;
      simulationActive = active;
      shownPreview = preview;
    }
    viewport.setSampleCount(app.antialiasing);
    viewport.setLightingPreset(app.lightingPreset);
  }
  public function requestPaintPatch():Bool {
    return viewport == null || viewport.updateRetainedPaint();
  }
  function zoomTo(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport, scale:Float):Void {
    zoom = Math.max(NEAREST, Math.min(FARTHEST, scale));
    viewport.setPresentationZoom(zoom);
    keepZoomFocus(app);
    app.invalidateView();
  }

  /** A zoom button at its limit is disabled and would drop the focus, and Escape with it, so the other one takes it. */
  function keepZoomFocus(app:ReferenceEditorApp):Void {
    final focused = app.ui.focus.focusedId;
    final ending = if (zoom <= NEAREST) zoomInId else if (zoom >= FARTHEST) zoomOutId else null;
    if (focused == null || ending == null || !focused.equals(ending)) return;
    final other = zoom <= NEAREST ? zoomOutId : zoomInId;
    if (other != null) _ = app.ui.focusWidget(other);
  }

  /** After the view was picked or reset, which also takes the zoom back to its own. */
  function viewChanged(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Void {
    zoom = viewport.presentationZoom();
    app.invalidateView();
  }

  /** Picks the assembly view, or null without a presentation. */
  static function viewSelect(viewport:EditorPerspectiveViewport, changed:() -> Void, minimum:Float = 0.0):Null<View> {
    final controller = viewport.presentation;
    if (controller == null) return null;
    final frame = viewport.presentationFrame();
    final style = LayoutStyle();
    style.width = LayoutAxis.grow(minimum);
    return Select<String>([for (view in controller.record.views) SelectOption<String>(view.id, view.label,
      view.id)], frame?.view ?? controller.cursor.view, id -> {
        viewport.selectPresentationView(id);
        changed();
      }, style, accessibilityLabel: "Inspection camera view");
  }

  /** View choice while a simulation or geometry preview is active. */
  static function liveViews(viewport:EditorPerspectiveViewport, changed:() -> Void):View {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4};
    final rows:Array<Keyed> = [];
    final select = viewSelect(viewport, changed);
    if (select != null) rows.push(Keyed("view", select));
    rows.push(Keyed("reset", resetButton(viewport, changed, "Reset view")));
    rows.push(Keyed("locked",
      paragraph("Stop the simulation or preview to explode the assembly or step through procedures.")));
    return Column(rows, style);
  }

  /** Returns to the default view and zoom. Its accessible name tells it from the scene card's. */
  static function resetButton(viewport:EditorPerspectiveViewport, changed:() -> Void, label:String):Button
    return Button(label, null, () -> {
      viewport.resetPresentation();
      changed();
    }, accessibilityLabel: label + " of inspection camera");

  static function paragraph(text:String):Text
    return Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  /** Leaves picture in picture without opening the dock tab. */
  function closeOverlay(app:ReferenceEditorApp):Void {
    setOverlay(false);
    app.invalidateView();
  }

  static function toolRowStyle():LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4,
      rowGap = 4,
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap
    };
    return style;
  }

  /**
   * Picture in picture: one wrapping row of controls on a panel of its own, and the rest is picture. Exploding and
   * procedures need more room, and stay in the docked panel. Escape closes it while the focus is inside.
   */
  function buildOverlay(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):View {
    final tokens:ThemeTokens = app.appearance.theme.tokens;
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      childGap = 4,
      padding = Insets(6, 6, 6, 6),
      background = tokens.surface
    };
    final tools:Array<Keyed> = [];
    final select = viewSelect(viewport, () -> viewChanged(app, viewport), 96);
    if (select != null) tools.push(Keyed("view", select));
    for (tool in zoomTools(app, viewport)) tools.push(tool);
    tools.push(Keyed("reset", resetButton(viewport, () -> viewChanged(app, viewport), "Reset")));
    tools.push(Keyed("presentation", Button("Dock", null, () -> {
      setOverlay(false);
      app.openInspectionCamera();
    })));
    tools.push(Keyed("close", Button("", null, () -> closeOverlay(app), leadingIcon: IconName.Close,
      accessibilityLabel: "Close inspection camera")));
    final keys = RootModifier();
    keys.on(UiEventKind.KeyDown, event -> {
      if (event.key != UiKey.Escape || event.defaultPrevented) return;
      closeOverlay(app);
      event.preventDefault();
      event.stopPropagation();
    });
    return keys.modify(Column([
      Keyed("tools", Row(tools, toolRowStyle())),
      Keyed("camera", SizedBox(viewport.view(), LayoutAxis.grow(), LayoutAxis.grow()))
    ], style));
  }

  /** Zoom buttons, off at their limits, around the zoom they have reached. */
  function zoomTools(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Array<Keyed> {
    // The viewport reports a wheel zoom through `zoom`, which this read follows.
    final _ = zoom;
    final scale = viewport.presentationZoom();
    final closer = Button("Zoom +", null, () -> zoomTo(app, viewport, viewport.presentationZoom() / ZOOM_STEP),
      scale > NEAREST);
    final farther = Button("Zoom -", null, () -> zoomTo(app, viewport, viewport.presentationZoom() * ZOOM_STEP),
      scale < FARTHEST);
    return [
      Keyed("zoom-in", RootModifier().onRoot(root -> zoomInId = root.id).modify(closer)),
      Keyed("zoom-level", Text('${Math.round(100 / scale)}%')),
      Keyed("zoom-out", RootModifier().onRoot(root -> zoomOutId = root.id).modify(farther))
    ];
  }

  public function build(app:ReferenceEditorApp, inOverlay:Bool = false):View {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 4};
    final rows:Array<Keyed> = [];
    if (overlay && !inOverlay) {
      final dock = Button("Dock camera here", null, () -> {
        setOverlay(false);
        app.invalidateView();
      });
      return Column([
        Keyed("notice", paragraph("Camera is shown in the main viewport.")),
        Keyed("dock", dock)
      ],
        style);
    }
    if (app.session.presentation == null) return paragraph("Open an assembly to inspect its views.");
    if (app.hostContext == null) return paragraph("Inspection rendering requires the desktop GPU host.");
    final currentViewport = viewport;
    if (currentViewport == null) return paragraph("Inspection camera is not ready.");
    final activeViewport = currentViewport;
    if (inOverlay) return buildOverlay(app, activeViewport);
    // The picture and the way out to picture in picture come first, so a short dock shows both without scrolling.
    final tools = zoomTools(app, activeViewport);
    tools.push(Keyed("presentation", Button("Picture in picture", null, () -> {
      setOverlay(true);
      app.workspace.close("inspection-camera");
      app.workspace.activate("perspective");
      app.invalidateView();
    })));
    rows.push(Keyed("tools", Row(tools, toolRowStyle())));
    rows.push(Keyed("camera",
      SizedBox(activeViewport.view(), LayoutAxis.grow(), LayoutAxis.grow(PICTURE_MINIMUM))));
    // The shared controls lock while a simulation or preview is active, as explode and procedures move parts; a view
    // only looks.
    rows.push(Keyed("views",
      activeViewport.presentationControlsEnabled() ? PresentationControls.build(activeViewport,
      () -> viewChanged(app, activeViewport)) : liveViews(activeViewport, () -> viewChanged(app, activeViewport))));
    rows.push(Keyed("caption", paragraph("Orbit / pan / wheel zoom · independent view")));
    // The picture takes the room a tall dock has left, and a short dock scrolls to the rest.
    return ScrollView(Column(rows, style), EditorStyles.fillStyle(), label: "Inspection camera controls",
      fillViewport: true);
  }
}

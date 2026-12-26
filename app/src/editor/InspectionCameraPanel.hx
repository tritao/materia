package app.editor;

import std.Observable;

import app.EditorPerspectiveViewport;
import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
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

/** One independent presentation cursor, hosted either in a dock or a picture-in-picture layer. */
@:access(app.Main.ReferenceEditorApp) class InspectionCameraPanel implements Observable implements std.Disposable {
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
  var shownPreview:Null<app.ProjectKinematicPreview> = null;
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
    if (viewport != null) viewport.preparePresentationFrame();
  }
  public function dispose():Void {
    if (viewport != null) viewport.dispose();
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
    var presentation = app.session.presentation;
    if (presentation == null || app.hostContext == null) return;
    var viewport = this.viewport;
    if (viewport == null) {
      viewport = new EditorPerspectiveViewport("inspection-camera-view", app.scene, app.hostContext,
        accessibleName: "Inspection camera GPU view");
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
    var frame = app.currentFramePresentation();
    // A geometry preview poses the parts as a simulation does, here as in the main viewport.
    var preview = app.kinematicPreview;
    var active = app.simulation.isActive() || preview != null, revision = frame == null ? 0 : frame.revision;
    if (simulationRevision != revision || simulationActive != active || shownPreview != preview) {
      viewport.setSimulationState(active, frame == null ? [] : frame.environment, revision);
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
    var focused = app.ui.focus.focusedId;
    var ending = zoom <= NEAREST ? zoomInId : zoom >= FARTHEST ? zoomOutId : null;
    if (focused == null || ending == null || !focused.equals(ending)) return;
    var other = zoom <= NEAREST ? zoomOutId : zoomInId;
    if (other != null) _ = app.ui.focusWidget(other);
  }

  /** After the view was picked or reset, which also takes the zoom back to its own. */
  function viewChanged(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Void {
    zoom = viewport.presentationZoom();
    app.invalidateView();
  }

  /** Picks the assembly view, or null without a presentation. */
  static function viewSelect(viewport:EditorPerspectiveViewport, changed:Void->Void, minimum:Float = 0.0):Null<View> {
    var controller = viewport.presentation;
    if (controller == null) return null;
    var frame = viewport.presentationFrame();
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow(minimum);
    return new Select<String>([for (view in controller.record.views) new SelectOption<String>(view.id, view.label,
      view.id)], frame == null ? controller.cursor.view : frame.view, id -> {
        viewport.selectPresentationView(id);
        changed();
      }, style, accessibilityLabel: "Inspection camera view");
  }

  /** View choice while a simulation or geometry preview is active. */
  static function liveViews(viewport:EditorPerspectiveViewport, changed:Void->Void):View {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4};
    var rows:Array<Keyed> = [];
    var select = viewSelect(viewport, changed);
    if (select != null) rows.push(new Keyed("view", select));
    rows.push(new Keyed("reset", resetButton(viewport, changed, "Reset view")));
    rows.push(new Keyed("locked",
      paragraph("Stop the simulation or preview to explode the assembly or step through procedures.")));
    return new Column(rows, style);
  }

  /** Returns to the default view and zoom. Its accessible name tells it from the scene card's. */
  static function resetButton(viewport:EditorPerspectiveViewport, changed:Void->Void, label:String):Button
    return new Button(label, null, () -> {
      viewport.resetPresentation();
      changed();
    }, accessibilityLabel: label + " of inspection camera");

  static function paragraph(text:String):Text
    return new Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  /** Leaves picture in picture without opening the dock tab. */
  function closeOverlay(app:ReferenceEditorApp):Void {
    setOverlay(false);
    app.invalidateView();
  }

  static function toolRowStyle():LayoutStyle {
    var style = new LayoutStyle {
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
    var tokens:ThemeTokens = app.appearance.theme.tokens;
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      childGap = 4,
      padding = new Insets(6, 6, 6, 6),
      background = tokens.surface
    };
    var tools:Array<Keyed> = [];
    var select = viewSelect(viewport, () -> viewChanged(app, viewport), 96);
    if (select != null) tools.push(new Keyed("view", select));
    for (tool in zoomTools(app, viewport)) tools.push(tool);
    tools.push(new Keyed("reset", resetButton(viewport, () -> viewChanged(app, viewport), "Reset")));
    tools.push(new Keyed("presentation", new Button("Dock", null, () -> {
      setOverlay(false);
      app.openInspectionCamera();
    })));
    tools.push(new Keyed("close", new Button("", null, () -> closeOverlay(app), leadingIcon: IconName.Close,
      accessibilityLabel: "Close inspection camera")));
    var keys = new RootModifier();
    keys.on(UiEventKind.KeyDown, event -> {
      if (event.key != UiKey.Escape || event.defaultPrevented) return;
      closeOverlay(app);
      event.preventDefault();
      event.stopPropagation();
    });
    return keys.modify(new Column([
      new Keyed("tools", new Row(tools, toolRowStyle())),
      new Keyed("camera", new SizedBox(viewport, LayoutAxis.grow(), LayoutAxis.grow()))
    ], style));
  }

  /** Zoom buttons, off at their limits, around the zoom they have reached. */
  function zoomTools(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Array<Keyed> {
    // The viewport reports a wheel zoom through `zoom`, which this read follows.
    var _ = zoom;
    var scale = viewport.presentationZoom();
    var closer = new Button("Zoom +", null, () -> zoomTo(app, viewport, viewport.presentationZoom() / ZOOM_STEP),
      scale > NEAREST);
    var farther = new Button("Zoom -", null, () -> zoomTo(app, viewport, viewport.presentationZoom() * ZOOM_STEP),
      scale < FARTHEST);
    return [
      new Keyed("zoom-in", new RootModifier().onRoot(root -> zoomInId = root.id).modify(closer)),
      new Keyed("zoom-level", new Text('${Math.round(100 / scale)}%')),
      new Keyed("zoom-out", new RootModifier().onRoot(root -> zoomOutId = root.id).modify(farther))
    ];
  }

  public function build(app:ReferenceEditorApp, inOverlay:Bool = false):View {
    var style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 4};
    var rows:Array<Keyed> = [];
    if (overlay && !inOverlay) {
      var dock = new Button("Dock camera here", null, () -> {
        setOverlay(false);
        app.invalidateView();
      });
      return new Column([
        new Keyed("notice", paragraph("Camera is shown in the main viewport.")),
        new Keyed("dock", dock)
      ],
        style);
    }
    if (app.session.presentation == null) return paragraph("Open an assembly to inspect its views.");
    if (app.hostContext == null) return paragraph("Inspection rendering requires the desktop GPU host.");
    var currentViewport = viewport;
    if (currentViewport == null) return paragraph("Inspection camera is not ready.");
    final activeViewport = currentViewport;
    if (inOverlay) return buildOverlay(app, activeViewport);
    // The picture and the way out to picture in picture come first, so a short dock shows both without scrolling.
    var tools = zoomTools(app, activeViewport);
    tools.push(new Keyed("presentation", new Button("Picture in picture", null, () -> {
      setOverlay(true);
      app.workspace.close("inspection-camera");
      app.workspace.activate("perspective");
      app.invalidateView();
    })));
    rows.push(new Keyed("tools", new Row(tools, toolRowStyle())));
    rows.push(new Keyed("camera",
      new SizedBox(activeViewport, LayoutAxis.grow(), LayoutAxis.grow(PICTURE_MINIMUM))));
    // The shared controls lock while a simulation or preview is active, as explode and procedures move parts; a view
    // only looks.
    rows.push(new Keyed("views",
      activeViewport.presentationControlsEnabled() ? PresentationControls.build(activeViewport,
      () -> viewChanged(app, activeViewport)) : liveViews(activeViewport, () -> viewChanged(app, activeViewport))));
    rows.push(new Keyed("caption", paragraph("Orbit / pan / wheel zoom · independent view")));
    // The picture takes the room a tall dock has left, and a short dock scrolls to the rest.
    return new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle(), label: "Inspection camera controls",
      fillViewport: true);
  }
}

package materia.framing.ui;

import materia.bim.ui.ArchitectureGeometry;
import materia.bim.ui.ArchitectureInspector;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.ArchitectureWorkbenchHooks.ArchitectureProjector;
import materia.bim.ui.ArchitectureWorkbenchHooks.FramingFindingInspector;
import app.core.editor.chrome.RibbonBar.RibbonTab;
import haxeon.ui.hxon.HxonSchemaInspector;
import app.core.project.SceneFileDialogs;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneSurfaceTools;
import app.core.ui.SceneSurface.SceneVisibilityState;
import app.core.ui.ViewportParameters;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import materia.bim.core.Wall;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import materia.framing.authoring.SteelEdit;
import materia.framing.authoring.SteelLayout;
import materia.framing.authoring.SteelLayout.SteelRules;
import materia.framing.authoring.SteelTemplates;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.style.StyleEnvironment.ScrollbarVisibility;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.scene.SceneObjectData;
import std.Observable;
import std.collections.ReadonlyArray;
import std.document.Block;

/** Panels ask for the overlay while they build, when the workbench's own observed fields cannot be written. */
private class OverlayCache {
  var last:Null<ConnectionOverlay>;

  public function new() {}

  public function of(frame:materia.framing.ResolvedFraming):ConnectionOverlay {
    final old = last;
    if (old != null && old.matches(frame)) return old;
    final next = ConnectionOverlay(frame);
    last = next;
    return next;
  }

  public function clear():Void {
    last = null;
  }
}

/** Document-local LGS workbench. Changes are committed through the owning architecture session. */
class LgsWorkbench implements Workbench implements ArchitectureProjector implements FramingFindingInspector implements Observable {
  /** The view modes, in the order they are offered. */
  static final VIEWS:ReadonlyArray<String> = ["Architecture", "Steel", "Combined", "Isolate"];
  /** How tall the controls grow before they scroll, which leaves the selected element's properties in sight below. */
  static inline final CONTROLS_HEIGHT = 300.0;
  /** How narrow a menu becomes before its row breaks. */
  static inline final MENU_WIDTH = 90.0;

  public private(set) var mode = "Combined";
  public private(set) var isolated = "";
  public var profile = "C90S41";
  public var spacing = 400;
  public var systemId = "";
  public var systemName = "";
  public private(set) var batch:Array<String> = [];
  var enabled = false;
  var previousSelection = "";
  var saved:Array<SceneVisibilityState> = [];
  var originalDetail:Null<String>;
  public var automatic = false;
  public var exteriorId = "";
  public var interiorId = "";
  public var bearingId = "";
  public var scopeId = "";
  public var includeFramed = false;
  public var autoBase = true;
  public var floorProfile = "";
  public var joistAxis = "auto";
  public var joistSpacing = 300;
  public var replaceFloors = false;
  public var roofPattern = "";
  public var cassetteSpacing = 600;
  public private(set) var previewRevision = 0;
  var proposal:Null<SteelLayout>;
  public private(set) var highlight:Null<ConnectionFocus>;
  var originalLayout:Null<SteelLayout>;
  var originalFocus:Null<ConnectionFocus>;
  var repairLabel = "";
  var rimPanel = "";
  public var inspection = "Off";
  final overlays = OverlayCache();

  public function overlay(state:ArchitectureSession):Null<ConnectionOverlay> {
    final frame = FramingBimCapability.resolved(state.geometry);
    if (!enabled || automatic || state.draft != state.accepted || frame == null
      || frame.building != state.plan.building) {
      return null;
    }
    return overlays.of(frame);
  }

  public function inspectFinding(state:ArchitectureSession, scene:SceneSurface, index:Int):Void {
    final data = overlay(state);
    if (data == null || index < 0 || index >= data.issues.length) return;
    final issue = data.issues[index];
    inspection = "Issues";
    data.selectedFloor = issue.code == "FLOOR_SUPPORT" ? issue.host : "";
    if (data.selectedFloor != "") {
      final diagnostic = data.floorFocus();
      if (diagnostic != null) {
        diagnostic.zoom(state);
        previewRevision++;
        state.reportFramingStatus(diagnostic.diagnostic?.issue?.reason ?? issue.detail);
        return;
      }
    }
    final target = data.target(issue);
    final owner = issue.host.split("/")[0];
    final key = scene.sceneObject(ConnectionOverlay.sceneId(target)) == null ? owner : target;
    locate(state, scene, key);
    if (scene.selectedId == ConnectionOverlay.sceneId(key)) {
      final focus = state.frameSelection;
      if (!ConnectionFocus.member(data.audit, target, issue.connection).zoom(state) && focus != null) focus();
      state.reportFramingStatus(issue.code + " #" + issue.host + " " + issue.detail);
    }
  }

  public function previewFloor(state:ArchitectureSession, panel:String):Void {
    if (!enabled || automatic || state.draft != state.accepted) return;
    rimPanel = panel;
    automatic = true;
    previewLayout(state);
    final p = currentPreview(state);
    if (p == null) {
      cancelLayout();
      return;
    }
    if (p.supports.reviews.length > 0) inspectSupport(state, 0);
  }

  function rules():SteelRules return rimPanel != "" ? SteelRules("", "", "", autoBase: true,
    rimPanel:) : SteelRules(exteriorId, interiorId, bearingId, scopeId, includeFramed, autoBase,
    floorProfile, joistAxis, joistSpacing, replaceFloors, roofPattern, cassetteSpacing);

  public function currentPreview(state:ArchitectureSession):Null<SteelLayout> {
    final p = proposal;
    return (enabled && automatic && p != null && p.base == state.plan && state.draft == state.accepted
      && p.rules.same(rules())) ? p : null;
  }

  function resetReview():Void {
    highlight = null;
    originalLayout = null;
    originalFocus = null;
    repairLabel = "";
  }

  function showFocus(state:ArchitectureSession, item:ConnectionFocus):Void {
    highlight = item;
    previewRevision++;
    item.zoom(state);
  }

  public function inspectSupport(state:ArchitectureSession, index:Int):Void {
    final p = currentPreview(state);
    if (p == null || index < 0 || index >= p.supports.reviews.length) return;
    final review = p.supports.reviews[index];
    final d = review.diagnostic;
    if (d != null) showFocus(state, ConnectionFocus.rim(d));
    state.reportFramingStatus(review.reason);
  }

  public function previewRepair(state:ArchitectureSession, axis:String, spacing:Int):Void {
    final p = currentPreview(state);
    final d = highlight?.diagnostic;
    if (p == null || d == null || originalLayout != null) return;
    switch p.repair(d, axis, spacing, materia.framing.geometry.WallInterference.check) {
      case Err(reason): state.reportFramingStatus("No repair applied. " + reason);
      case Ok(next):
        originalLayout = p;
        originalFocus = highlight;
        proposal = next;
        highlight = null;
        previewRevision++;
        repairLabel = "Level #" + d.level + " · " + axis.toUpperCase() + " span · " + spacing + " mm";
        state.reportFramingStatus("Repair preview · " + repairLabel);
    }
  }

  public function restorePreview(state:ArchitectureSession):Void {
    final before = originalLayout;
    final previous = originalFocus;
    if (currentPreview(state) == null || before == null) return;
    proposal = before;
    resetReview();
    if (previous != null) showFocus(state, previous);
    state.reportFramingStatus(previous?.diagnostic?.issue?.reason ?? "");
  }

  public function cancelLayout():Void {
    resetReview();
    proposal = null;
    automatic = false;
    rimPanel = "";
  }

  public function previewLayout(state:ArchitectureSession):Void {
    resetReview();
    proposal = null;
    if (!enabled || !automatic) return;
    if (state.draft != state.accepted) {
      state.reportFramingStatus("Resolve or revert the HXON draft first.");
      return;
    }
    switch SteelLayout.preview(state.plan, rules(), materia.framing.geometry.WallInterference.check) {
      case Err(problem): state.reportFramingStatus(problem);
      case Ok(layout):
        previewRevision++;
        proposal = layout;
        state.reportFramingStatus("");
    }
  }

  public function applyAutomatic(state:ArchitectureSession):Void {
    final p = currentPreview(state);
    if (p == null) {
      state.reportFramingStatus("Preview the current plan and framing rules first.");
      return;
    }
    if (state.create(p.accept(state.plan, rules()))) {
      batch = [];
      cancelLayout();
    }
  }

  final description:WorkbenchDescriptor;

  public function new(final owner:ArchitectureSession) {
    description = WorkbenchDescriptor(id(), title(), Architecture,
      title() + " tools for building documents", false, [for (command in commands(owner)) command.id]);
  }

  public function descriptor():WorkbenchDescriptor return description;
  public function id():String return "lgs";
  public function title():String return "LGS";
  public function active():Bool return enabled;

  public function setActive(next:Bool):Void {
    if (next != enabled) toggle(owner, owner.currentScene());
  }

  public function registerCommands(registry:CommandRegistry, _host:WorkbenchHost):Void
    registry.registerAll(commands(owner));

  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> {
    final scene = context.scene;
    return scene == null || context.documentOwner != owner ? [] : [tab(owner, scene)];
  }

  public function ribbonControls(context:WorkbenchContext):Array<Array<Keyed>> {
    final scene = context.scene;
    return scene == null || context.documentOwner != owner ? [] : controls(owner, scene, context.files);
  }

  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void {
    if (context.documentOwner == owner) properties(owner, selectedId, rows);
  }

  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> {
    final scene = context.scene;
    return scene == null || context.documentOwner != owner ? null : handles(owner, scene);
  }

  public function projectArchitecture(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void
    project(geometry, records);

  public function inspectFramingFinding(state:ArchitectureSession, scene:SceneSurface, index:Int):Void {
    if (!active()) toggle(state, scene);
    if (automatic) cancelLayout();
    inspectFinding(state, scene, index);
  }

  public function handles(state:ArchitectureSession, scene:SceneSurface):Null<ViewportParameters>
    return StudHandles(state, scene, this);

  static function wall(state:ArchitectureSession, scene:SceneSurface):Null<Wall> {
    final key = ArchitectureGeometry.sourceId(scene.selectedId);
    for (level in state.plan.levels) {
      for (w in level.walls) {
        if (w.id == key) return w;
      }
    }
    return null;
  }

  public function toggle(state:ArchitectureSession, scene:SceneSurface):Void {
    if (!enabled) {
      previousSelection = scene.selectedId;
      saved = SceneSurfaceTools.snapshotVisibility(scene);
      originalDetail = state.detailedFramingWall;
      enabled = true;
      return;
    }
    final old = mode;
    final target = isolated;
    mode = "Combined";
    isolated = "";
    if (!state.refreshView()) {
      mode = old;
      isolated = target;
      return;
    }
    cancelLayout();
    enabled = false;
    inspection = "Off";
    overlays.clear();
    batch = [];
    saved = [];
    if (state.detailedFramingWall != originalDetail) state.showFramingDetail(originalDetail);
    if (previousSelection == "scene" || scene.sceneObject(previousSelection) != null)
      _ = scene.select(previousSelection);
  }

  public function view(state:ArchitectureSession, scene:SceneSurface, next:String):Void {
    final selected = wall(state, scene);
    if (!VIEWS.contains(next)) return;
    if (next == "Isolate" && (selected == null || selected.assembly.wallContribution != SteelFraming.ID)) {
      state.reportFramingStatus("Select a framed wall or one of its members.");
      return;
    }
    if (!enabled) toggle(state, scene);
    final old = mode;
    final target = isolated;
    isolated = next == "Isolate" && selected != null ? selected.id : "";
    mode = next;
    if (!state.refreshView()) {
      mode = old;
      isolated = target;
      return;
    }
    if (selected != null && !scene.isVisible(scene.selectedId)) {
      final host = "hxon:" + selected.id;
      if (scene.isVisible(host)) {
        _ = scene.select(host);
      }
      else {
        final first =
          scene.sceneItems().find(item -> item.id.startsWith(host + ":derived:") && scene.isVisible(item.id));
        if (first != null) _ = scene.select(first.id);
      }
    }
  }

  public function project(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void {
    if (!enabled) return;
    final frame = FramingBimCapability.resolved(geometry);
    final steel:Map<String, Bool> = [];
    final hosts:Map<String, Bool> = [];
    final skins:Map<String, Bool> = [];
    function part(key:String):String {
      final pair = key.splitOnce("/");
      return "hxon:" + (pair == null ? key : pair.before + ":derived:" + pair.after);
    }
    if (frame != null) {
      for (run in frame.walls) {
        final key = "hxon:" + run.wall.id;
        hosts.set(key, true);
        for (e in run.schedule) steel.set(key + ":derived:" + e.member.component.id, true);
        for (p in run.sheathing) skins.set(key + ":derived:" + p.component.id, true);
        for (pin in run.rivets) steel.set(part(pin.id), true);
      }
      for (f in frame.floors) {
        final key = "hxon:" + f.panel.id;
        if (f.panel.ceiling == null) hosts.set(key, true);
        for (e in f.schedule) steel.set(key + ":derived:" + e.member.component.id, true);
        for (p in f.rivets) steel.set(part(p.id), true);
        for (a in f.foundations) steel.set(part(a.id), true);
      }
      for (unit in frame.cassettes) {
        hosts.set("hxon:" + unit.roof.spec.id, true);
        for (e in unit.schedule) steel.set(part(unit.id + "/" + e.member.component.id), true);
        for (pin in unit.rivets) steel.set(part(pin.id), true);
      }
      for (roof in frame.purlins) {
        hosts.set("hxon:" + roof.roof.spec.id, true);
        for (p in roof.parts) steel.set(ArchitectureFramingGeometry.roofSteelId(roof, p), true);
      }
      for (unit in frame.serviceFrames) {
        for (p in unit.parts)
          steel.set(ArchitectureFramingGeometry.serviceSteelId(unit, p), true);
      }
      for (a in frame.anchors) steel.set(part(a.id), true);
      for (a in frame.bearings) steel.set(part(a.id), true);
      for (p in frame.dowels) steel.set(part(p.id), true);
    }
    final prior = [for (s in saved) s.id => s];
    final valid = hosts.exists("hxon:" + isolated);
    final hasSteel = steel.iterator().hasNext();
    for (item in records) {
      final old = prior.get(item.id);
      if (mode == "Architecture") {
        if (hosts.exists(item.id)) item.visible = true;
        else if (steel.exists(item.id) || skins.exists(item.id)) item.visible = false;
      } else if (hasSteel && (mode == "Steel" || (mode == "Isolate" && valid))) {
        item.visible = steel.exists(item.id) && (mode == "Steel" || ArchitectureGeometry.sourceId(item.id) == isolated);
      } else if (old != null && !hosts.exists(item.id)) {
        item.visible = old.visible;
        item.hiddenBy = old.hiddenBy.copy();
      }
    }
  }

  public function mark(state:ArchitectureSession, scene:SceneSurface):Void {
    final w = wall(state, scene);
    if (w == null) {
      state.reportFramingStatus("Select a wall to add it to the batch.");
      return;
    }
    batch = batch.contains(w.id) ? batch.filter(key -> key != w.id) : batch.concat([w.id]);
  }

  public function frameWalls(state:ArchitectureSession, scene:SceneSurface):Void {
    applyLayout(state, scene, false);
  }

  public function applySystem(state:ArchitectureSession, scene:SceneSurface):Void {
    applyLayout(state, scene, true);
  }

  function applyLayout(state:ArchitectureSession, scene:SceneSurface, useSystem:Bool):Void {
    final w = wall(state, scene);
    final ids = if (batch.length > 0) batch else if (w == null) [] else [w.id];
    if (state.draft != state.accepted) {
      state.reportFramingStatus("Resolve the HXON draft first.");
      return;
    }
    final next = useSystem ? SteelTemplates.apply(state.plan, ids, systemId) : SteelEdit.frame(state.plan, ids, profile,
      spacing);
    if (!state.create(next)) return;
    batch = [];
    _ = scene.select("hxon:" + ids[0]);
    view(state, scene, "Steel");
  }

  public function saveSystem(state:ArchitectureSession, scene:SceneSurface):Void {
    final w = wall(state, scene);
    if (w == null) {
      state.reportFramingStatus("Select a framed wall.");
      return;
    }
    if (!state.create(SteelTemplates.capture(state.plan, w, systemName))) return;
    final saved = SteelTemplates.list(state.plan).find(s -> s.name == systemName.trim());
    systemId = saved == null ? "" : saved.id;
    systemName = "";
  }

  public function connections(state:ArchitectureSession, selected:String):Array<String> {
    final entry = FramingInspector.member(state, selected);
    final keys:Array<String> = [];
    if (entry != null) {
      for (op in entry.operations) {
        if (op.bore != null
          && !keys.contains(op.bore.id)) {
          keys.push(op.bore.id);
        }
      }
    }
    return keys;
  }

  /** Follow the actual bore IDs, including through-bolts shared with other panels. */
  public function mates(state:ArchitectureSession, selected:String):Array<String> {
    final result:Array<String> = [];
    final frame = FramingBimCapability.resolved(state.geometry);
    if (frame == null || !selected.contains(":derived:")) return result;
    final key = selected.removePrefix("hxon:").replace(":derived:", "/");
    for (r in frame.walls) {
      for (e in r.schedule) {
        if (e.operations.exists(o -> o.bore?.id == key)) result.push(r.wall.id + "/" + e.member.component.id);
      }
    }
    for (f in frame.floors) {
      for (e in f.schedule) {
        if (e.operations.exists(o -> o.bore?.id == key)) result.push(f.panel.id + "/" + e.member.component.id);
      }
    }
    return result;
  }

  public function locate(state:ArchitectureSession, scene:SceneSurface, key:String):Void {
    final target = ConnectionOverlay.sceneId(key);
    if (scene.sceneObject(target) == null) {
      state.reportFramingStatus("This item has no visible scene object.");
      return;
    }
    if (!scene.isVisible(target)) view(state, scene, "Steel");
    _ = scene.select(target);
  }

  function openAndMark(state:ArchitectureSession, scene:SceneSurface):Void {
    if (!enabled) toggle(state, scene);
    mark(state, scene);
  }

  function openAndFrame(state:ArchitectureSession, scene:SceneSurface):Void {
    if (!enabled) toggle(state, scene);
    frameWalls(state, scene);
  }

  /** What the ribbon tab offers, for the command palette and shortcuts. */
  public function commands(state:ArchitectureSession):Array<Command> {
    final views = [for (name in VIEWS) Command("lgs.view-" + name.toLowerCase(), "LGS view: " + name,
      () -> view(state, state.currentScene(), name), checked: () -> enabled && mode == name)];
    return [
      Command("lgs.toggle", "LGS framing controls", () -> toggle(state, state.currentScene()),
        checked: () -> enabled),
      Command("lgs.mark-wall", "Mark wall for LGS framing", () -> openAndMark(state, state.currentScene()),
        enabled: () -> wall(state, state.currentScene()) != null),
      Command("lgs.frame-walls", "Frame walls with LGS", () -> openAndFrame(state, state.currentScene()),
        enabled: () -> batch.length > 0 || wall(state, state.currentScene()) != null)
    ].concat(views);
  }

  public function tab(state:ArchitectureSession, scene:SceneSurface):RibbonTab {
    function command(key:String, label:String, icon:IconName, hint:String, run:() -> Void,
        pressed:Bool = false):app.core.editor.chrome.RibbonBar.RibbonItem
      return {id: "lgs-" + key, label: label, icon: icon, hint: hint, onClick: run, active: pressed};
    return {
      id: id(),
      label: title(),
      groups: [
        {
          id: "framing",
          items: [
            command("open", enabled
              ? "Close LGS" : "Open LGS", IconName.Sliders, "Toggle framing controls", () -> toggle(state, scene),
              enabled),
            command("mark", "Mark wall", IconName.Plus, "Include this wall in the batch",
              () -> openAndMark(state, scene)),
            command("frame", "Frame walls", IconName.Building, "Apply the current stud profile and spacing",
              () -> openAndFrame(state, scene))
          ]
        },
        {
          id: "display",
          items: [for (name in VIEWS)
            command(name, name, IconName.Cube, name + " in the 3D viewport", () -> view(state, scene, name),
            enabled && mode == name)]
        }
      ]
    };
  }

  public function properties(state:ArchitectureSession, selected:String, rows:Array<PropertyDescriptor>):Void {
    FramingInspector.appendProperties(state, selected, rows);
    if (!enabled) return;
    final host = ArchitectureGeometry.sourceId(selected);
    for (level in state.plan.levels) {
      for (w in level.walls) {
        if (w.id == host
          && w.assembly.wallContribution == SteelFraming.ID) {
          final plan = state.plan;
          function distance(key:String, label:String, current:Float,
              change:(Int) -> Result<materia.arch.Plan, String>):Void {
            final options = PropertyDescriptorOptions {category = "LGS layout", recordHistory = false,
              readOnly = state.accepted != state.draft, commit = (_, value, _) -> switch value {
                case Float(n) if (state.plan == plan && n >= 0 && n <= 2147483647 && n == Math.floor(n)):
                  state.create(change((n).toInt())) ? Applied : Rejected(state.message);
                default: Rejected("Select the current wall and enter whole millimetres");
              }
            };
            rows.unshift(PropertyDescriptor("lgs." + key, label, PropertyType.Float, () -> Float(current),
              (_, _) -> {},
              options));
          }
          function schemaSpacing(key:String, label:String, block:Null<Block>, current:Float,
              change:(Int) -> Result<materia.arch.Plan, String>):Void {
            if (block == null) {
              distance(key, label, current, change);
              return;
            }
            final policy = ArchitectureInspector.schemaPolicy(state, plan, (_, _, _, value) -> switch value {
              case Float(n) if (state.plan == plan && n >= 0 && n <= 2147483647 && n == Math.floor(n)):
                state.create(change((n).toInt()))
                  ? PropertyEditResult.Applied : PropertyEditResult.Rejected(state.message);
              default: PropertyEditResult.Rejected("Select the current wall and enter whole millimetres");
            });
            policy.referencePickers = false;
            policy.descriptorIdFor = (_, _, _) -> "lgs." + key;
            policy.categoryFor = (_, _, _) -> "LGS layout";
            policy.labelFor = (_, _, _, _, isFormula) -> label + (isFormula ? " (fx)" : "");
            policy.unitFor = (_, _, _) -> "";
            policy.valueFor = (_, _, _, _, _) -> PropertyValue.Float(current);
            policy.onReset = (b, name, _) -> ArchitectureInspector.resetBlockField(state, plan, b, name);
            final descriptor = HxonSchemaInspector.singleField(block, "studSpacing", policy);
            if (descriptor != null) rows.unshift(descriptor);
            else distance(key, label, current, change);
          }
          final linked = SteelTemplates.list(plan).exists(s -> s.id == w.assembly.id);
          if (linked) {
            final system = plan.binding.value.assembly.find(a -> a.header.id == w.assembly.id);
            if (system != null) {
              schemaSpacing("systemSpacing", "System spacing (mm)",
                plan.binding.document.byId(w.assembly.id), system.studSpacing.amount,
                n -> SteelTemplates.spacing(plan, w.assembly.id, n));
            }
          }
          schemaSpacing("spacing", linked ? "Wall spacing (mm)" : "Spacing (mm)", plan.wallBlock(host), w.studSpacing,
            n -> SteelTemplates.spacing(plan, host, n));
          final entry = FramingInspector.member(state, selected);
          if (entry != null && entry.member.role == "stud" && entry.member.bayEnd != "") {
            final m = entry.member;
            distance("along", "Stud start (mm)", m.component.along + w.startTrim,
              n -> SteelEdit.move(plan, host, m.component.id, m.bayEnd, n));
          }
        }
      }
    }
  }

  /** Up to `widest`, and narrower in a narrow Inspector, where a fixed width would pass its edge. */
  static function field(widest:Float):LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(MENU_WIDTH.min(widest), widest, 1.0, 0.0),
      height = LayoutAxis.fixed(28)
    };
    return style;
  }

  /** Text that wraps where the Inspector is too narrow for it. */
  static function label(key:String, value:String):Keyed
    return Keyed(key, Text(value, null, null, TextStyleOverride.paragraph(TextWrap.Word)));

  public function controls(state:ArchitectureSession, scene:SceneSurface,
      files:Null<SceneFileDialogs>):Array<Array<Keyed>> {
    final rows = controlRows(state, scene, files);
    if (!enabled) return rows;
    final bar = LayoutStyle {
      width = LayoutAxis.stretch(),
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6,
      rowGap = 4
    };
    // The right padding keeps the controls clear of the scrollbar.
    final stack = LayoutStyle {width = LayoutAxis.stretch(), childGap = 8, padding = Insets(0, 0, 12, 0)};
    // A wrapping row never narrows what it holds, so an only child goes in the column, which shortens or wraps it.
    final lines = [for (i in 0...rows.length)
      Keyed("line-" + i, rows[i].length == 1 ? rows[i][0] : Row(rows[i], bar))];
    final viewport = LayoutStyle {
      width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0),
      height = LayoutAxis.fit(0.0, CONTROLS_HEIGHT)
    };
    return [[Keyed("lgs-controls", ScrollView(Column(lines, stack), viewport, label: "LGS controls",
      scrollbarVisibility: ScrollbarVisibility.Always))]];
  }

  function controlRows(state:ArchitectureSession, scene:SceneSurface,
      files:Null<SceneFileDialogs>):Array<Array<Keyed>> {
    final rows:Array<Array<Keyed>> = [];
    final exports:Array<Keyed> = [];
    FramingInspector.appendActions(state, scene.selectedId, exports, files);
    if (!enabled) return exports.length == 0 ? [] : [exports];
    function menu(key:String, label:String, items:Array<SelectOption<String>>, current:String, width:Float,
        run:(String) -> Void):Keyed
      return Keyed(key, Select<String>(items, current, run, field(width), accessibilityLabel: label));
    function choices(values:Array<String>):Array<SelectOption<String>> return [for (s in values)
      SelectOption<String>(s, s, s)];
    function btn(key:String, label:String, run:() -> Void, ?name:String):Keyed
      return Keyed(key, Button(label, null, run, ellipsizeLabel: true, accessibilityLabel: name));
    final systems = SteelTemplates.list(state.plan);
    if (automatic) {
      if (rimPanel != "") {
        rows.push([label("panel-title", "Connect floor #" + rimPanel)]);
      }
      else {
        final levels = [SelectOption<String>("all", "Whole building", "")];
        for (l in state.plan.levels) levels.push(SelectOption<String>(l.id, l.label, l.id));
        rows.push([
          menu("scope", "Frame storey or building", levels, scopeId, 155, s -> scopeId = s),
          btn("existing", includeFramed ? "Include existing steel" : "Skip existing steel",
            () -> includeFramed = !includeFramed)
        ]);
        function mapping(key:String, title:String, id:String, set:(String) -> Void):Void {
          final items = [SelectOption<String>("skip", "Skip", "")];
          for (s in systems) items.push(SelectOption<String>(s.id, s.name + " #" + s.id, s.id));
          rows.push([label(key + "-title", title), menu(key, title + " system", items, id, 228, set)]);
        }
        mapping("exterior", "Exterior", exteriorId, s -> exteriorId = s);
        mapping("interior", "Interior", interiorId, s -> interiorId = s);
        mapping("bearing", "Bearing", bearingId, s -> bearingId = s);
        final profiles = [SelectOption<String>("off", "Skip floors", "")];
        for (preset in SteelPreset.floors()) {
          profiles.push(SelectOption<String>(preset.profile, preset.profile,
            preset.profile));
        }
        rows.push([
          label("deck-title", "Upper floors"),
          menu("deck-profile", "Floor joist profile", profiles, floorProfile, 178, s -> floorProfile = s)
        ]);
        if (floorProfile != "") {
          rows.push([
            label("span-label", "Span"),
            menu("deck-axis", "Joist span direction", choices(["auto", "x", "y"]), joistAxis, 83, s -> joistAxis = s),
            label("pitch-label", "Pitch mm"),
            menu("deck-spacing", "Joist spacing in mm", choices(["300", "400", "450", "600"]), '${joistSpacing}', 85,
              s -> joistSpacing = app.core.ui.DraftInput.integer(s).unwrapOr(300))
          ]);
          rows.push([btn("replace-floors", replaceFloors ? "Replace plain slabs and joists" : "Keep existing floors",
            () -> replaceFloors = !replaceFloors)]);
        }
        final patterns = [SelectOption<String>("off", "Skip roofs",
          "")].concat(choices(materia.framing.LatticeJoist.patterns()));
        rows.push([
          label("roof-title", "Gable and mono roofs"),
          menu("roof-pattern", "Roof lattice pattern", patterns, roofPattern, 178, s -> roofPattern = s)
        ]);
        if (roofPattern != "") {
          rows.push([
            label("roof-spacing-label", "Roof spacing mm"),
            menu("roof-spacing", "Roof joist spacing in mm", choices(["300", "400", "450", "600"]),
              '${cassetteSpacing}',
              85,
              s -> cassetteSpacing = app.core.ui.DraftInput.integer(s).unwrapOr(600))
          ]);
        }
        rows.push([btn("auto-base", autoBase ? "Auto anchors on" : "Auto anchors off", () -> autoBase = !autoBase)]);
      }
      final actions = [
        // The toolbar has a Preview of its own, for simulations.
        btn("preview", "Preview", () -> previewLayout(state), "Preview framing"),
        btn("cancel", "Cancel", cancelLayout, "Cancel framing preview")
      ];
      rows.push(actions);
      final pending = currentPreview(state);
      if (pending == null) return rows;
      final p:SteelLayout = pending;
      final bays = p.supports.floors.length + p.supports.roofs.length;
      final selectedRim = highlight?.diagnostic;
      if (originalLayout != null) {
        rows.push([label("repair-label", repairLabel)]);
        rows.push([btn("restore-layout", "Back to original preview", () -> restorePreview(state))]);
      } else if (selectedRim != null) {
        final d = selectedRim;
        rows.push([label("rim-range", "#" + d.panel + " / " + d.rim + " / " + d.issue.lo + "–" + d.issue.hi + " mm")]);
        if (d.marks.length > 0) rows.push([label("blocked-legend", "Red crosses · blocked   Yellow · obstacles")]);
        final run = p.frame.floors.find(f -> f.panel.id == d.panel);
        if (run != null && p.rules.autoBase && (p.rules.floorProfile == "" || p.supports.floors.contains(d.panel))
          && !run.storey.frameFixings.exists(f -> f.mode != "hanger")) {
          final panel = run.panel;
          final axis = panel.turned ? "x" : "y";
          final other = panel.turned ? "y" : "x";
          final repairs = [btn("rotate-rim", "Preview " + other.toUpperCase() + " span",
            () -> previewRepair(state, other, panel.joistSpacing))];
          final tighter = [600, 450, 400, 300].find(value -> value < panel.joistSpacing);
          if (tighter != null && d.issue.blocked) {
            final spacing:Int = tighter;
            repairs.push(btn("pitch-rim", "Try " + spacing + " mm", () -> previewRepair(state, axis, spacing)));
          }
          rows.push(repairs);
        }
      } else if (p.supports.reviews.exists(r -> r.diagnostic != null)) {
        rows.push([label("rim-help", "Red rim · select a support review to inspect")]);
      }
      for (id in p.supports.roofs) {
        var ties = 0;
        final units = p.frame.cassettes.filter(u -> u.roof.spec.id == id);
        for (u in units) {
          for (seat in u.bearings) ties += seat.tieStations.length;
        }
        rows.push([label("roof-" + id, "#" + id + " / " + (units.length == 1
          ? "1 cassette" : units.length + " cassettes") + " / " + ties + " ties / foundation paths verified")]);
      }
      if ((p.walls.length > 0 || bays > 0 || p.bearings.length > 0) && p.clashes.length == 0 && p.audit.errors == 0) {
        actions.push(btn("apply-layout", if (originalLayout != null) "Apply repair" else if (rimPanel != "")
          "Apply fixings" else if (bays == 0) "Apply " + p.walls.length + " walls" else "Apply framing",
          () -> applyAutomatic(state)));
      }
      for (floor in p.frame.floors) {
        if (p.supports.floors.contains(floor.panel.id)) {
          final panel = floor.panel;
          rows.push([label("floor-" + panel.id,
            "#" + panel.id + " / " + panel.floorProfile + " / " + (panel.turned ? "X" : "Y")
            + " " + panel.span() + " mm / " + panel.joistSpacing + " mm pitch")]);
        }
      }
      rows.push([label("summary", p.members + " proposed members in teal, " + p.skipped + " skipped walls")]);
      final affected = [SelectOption<String>("pick", p.walls.length + " affected walls", "")];
      for (run in p.frame.walls) {
        if (p.changed.exists(run.wall.id)) {
          final wall = run.wall;
          affected.push(SelectOption<String>(wall.id,
            wall.label + " #" + wall.id + " / " + wall.assembly.label + " (" + run.schedule.length + ")", wall.id));
        }
      }
      function focus(id:String):Void {
        if (id != "" && scene.sceneObject("hxon:" + id) != null) _ = scene.select("hxon:" + id);
      }
      rows.push([menu("affected", "Affected walls and member counts", affected, "", 320, focus)]);
      if (p.rules.autoBase || p.supports.reviews.length > 0) {
        final items = [for (review in p.supports.reviews) {
          host: review.wall,
          text: "#" + review.wall + " / " + review.reason
        }];
        var concrete = 0;
        for (a in p.anchors) {
          if (a.concrete()) concrete++;
          final host = a.run.wall.id;
          items.push({
            host: host,
            text: '#${host} / ${a.track} / ${a.description()} → #${a.supportId}/${a.target} at ${Math.round(a.x)}, ${Math.round(a.y)} mm'
          });
        }
        for (b in p.bearings) {
          final spec = b.spec;
          items.push({
            host: spec.target,
            text: '#${spec.frame} / ${spec.rim} rim / ${b.description()} → #${spec.target}/${b.member} at ${Math.round(b.x)}, ${Math.round(b.y)} mm'
          });
        }
        final title = concrete + " anchors, " + (p.anchors.length - concrete) + " base rivets, " + p.bearings.length
          + " rim fixings, " + p.supports.reviews.length + " to review";
        final options = [SelectOption<String>("summary", title, "")];
        for (i in 0...items.length) options.push(SelectOption<String>("base-" + i, items[i].text, '${i}'));
        rows.push([menu("base-fixings", "Proposed base fixings and support reviews", options, "", 320, s -> {
          final i = (switch app.core.ui.DraftInput.integer(s) {
            case Ok(n): n;
            case Err(_): null;
          });
          if (i != null && i >= 0 && i < items.length) {
            if (currentPreview(state) != p) return;
            focus(items[i].host);
            if (i < p.supports.reviews.length) {
              inspectSupport(state, i);
            }
            else {
              final slot = i - p.supports.reviews.length;
              final a = slot < p.anchors.length ? p.anchors[slot].id : p.bearings[slot - p.anchors.length].id;
              showFocus(state, ConnectionFocus.member(p.audit, "", a));
              state.reportFramingStatus(items[i].text);
            }
          }
        })]);
      }
      final clashes = p.clashes;
      final changed = p.changed;
      final spacers = p.audit.findings.filter(f -> f.code == "JUNCTION_SPACER"
        && (changed.exists(f.host) || changed.exists(f.connection)));
      final changes = [SelectOption<String>("summary",
        clashes.length + " clashes, " + p.adjustments.length + " fixes, " + spacers.length + " spacer rows", "")];
      final details = [for (hit in clashes) hit.detail()].concat(p.adjustments);
      for (row in spacers) details.push("#" + row.host + " / #" + row.connection + " " + row.detail);
      for (i in 0...details.length) changes.push(SelectOption<String>("detail-" + i, details[i], '${i}'));
      rows.push([menu("junctions", "Wall junction clashes and automatic fixes", changes, "", 320, s -> {
        final i = (switch app.core.ui.DraftInput.integer(s) {
          case Ok(n): n;
          case Err(_): null;
        });
        if (i != null && i >= 0 && i < details.length) {
          if (currentPreview(state) != p) return;
          if (i < clashes.length) {
            final part = clashes[i].a;
            focus(part.host);
            showFocus(state, ConnectionFocus.member(p.audit, part.host + "/" + part.member, part.pin));
          }
          state.reportFramingStatus(details[i]);
        }
      })]);
      for (profile => mm in p.cuts)
        rows.push([label("cut-" + profile, profile + "   " + Math.fround(mm / 10) / 100 + " m")]);
      for (material => area in p.finishes)
        rows.push([label("finish-" + material, material + "   " + Math.fround(area / 10000) / 100 + " m²")]);
      final findings = [SelectOption<String>("pick",
        "Building: " + p.audit.errors + " errors, " + p.audit.reviews + " reviews", "")];
      final issues = p.audit.findings.filter(f -> f.severity == "error" || f.severity == "review");
      for (f in issues) {
        findings.push(SelectOption<String>("issue-" + findings.length,
          f.severity + " " + f.code + " #" + f.host + " " + f.detail, '${findings.length}'));
      }
      rows.push([menu("findings", "Building connection audit", findings, "", 320, s -> {
        final index = (switch app.core.ui.DraftInput.integer(s) {
          case Ok(n): n;
          case Err(_): null;
        });
        if (index != null && index > 0 && index <= issues.length) {
          if (currentPreview(state) != p) return;
          final issue = issues[index - 1];
          focus(issue.host);
          final review = p.supports.reviews.find(r -> r.diagnostic?.panel == issue.host);
          final diag = review?.diagnostic;
          showFocus(state, diag != null && issue.code == "FLOOR_SUPPORT" ? ConnectionFocus.rim(diag)
            : ConnectionFocus.member(p.audit, issue.host + "/" + issue.member, issue.connection));
          state.reportFramingStatus(issue.code + " #" + issue.host + " " + issue.detail);
        }
      })]);
      return rows;
    }
    final data = overlay(state);
    if (data != null) {
      final options = [SelectOption<String>("summary",
        data.audit.errors + " errors, " + data.audit.reviews + " reviews", "")];
      for (i in 0...data.issues.length) {
        final issue = data.issues[i];
        options.push(SelectOption<String>("issue-" + i, issue.code + " / " + data.target(issue), '${i}'));
      }
      final displays = [
        SelectOption<String>("off", "Trace off", "Off"),
        SelectOption<String>("route", "Trace route", "Route"),
        SelectOption<String>("issues", "Show issues", "Issues")
      ];
      rows.push([menu("inspection", "Connection overlay", displays, inspection, 125, s -> inspection = s),
        menu("audit-issues", "Go to audit finding", options, "", 190, s -> {
          final index = (switch app.core.ui.DraftInput.integer(s) {
            case Ok(n): n;
            case Err(_): null;
          });
          if (index != null && overlay(state) == data) inspectFinding(state, scene, index);
        })]);
      if (inspection == "Issues" && data.selectedFloor != "") {
        final floor = data.selectedFloor;
        rows.push([btn("connect-floor", "Preview fixings for #" + floor, () -> {
          if (overlay(state) == data) previewFloor(state, floor);
        })]);
      }
      if (inspection == "Issues" && data.issues.length == 0)
        rows.push([label("issues-clear", "No connection issues found")]);
      if (inspection == "Route") {
        final key = ConnectionOverlay.selected(scene);
        final steps = data.audit.steps(key);
        if (steps.length == 0) {
          rows.push([label("route-help",
            data.audit.hasMember(key) ? "No verified route to a foundation" : "Select a framing member to trace")]);
        }
        else {
          rows.push([label("route-legend", "Yellow selection · Teal supports · Orange fixings")]);
          final end = steps[steps.length - 1].to;
          final path = [SelectOption<String>("end", steps.length + " fixings to #" + end, "")];
          for (i in 0...steps.length) {
            final step = steps[i];
            path.push(SelectOption<String>("step-" + i, (i + 1) + ". " + step.from + " → " + step.to, '${i}'));
          }
          rows.push([menu("route", "Follow foundation route", path, "", 320, s -> {
            final index = (switch app.core.ui.DraftInput.integer(s) {
              case Ok(n): n;
              case Err(_): null;
            });
            if (index == null || index < 0 || index >= steps.length || overlay(state) != data) return;
            final step = steps[index];
            locate(state, scene, step.from);
            state.reportFramingStatus(step.from + " → " + step.to + " via " + step.fastener);
          })]);
        }
      }
    }
    final selected = scene.selectedId;
    final w = wall(state, scene);
    final walls = [SelectOption<String>("pick", "Choose wall", "")];
    for (l in state.plan.levels) {
      for (item in l.walls)
        walls.push(SelectOption<String>(item.id, l.label + " / " + item.label, item.id));
    }
    // Refusing Isolate once it is chosen would leave the menu showing a view that is not on.
    final framed = w != null && w.assembly.wallContribution == SteelFraming.ID;
    final views = [for (name in VIEWS)
      SelectOption<String>(name, name, name, name != "Isolate" || framed || mode == name)];
    rows.push([menu("view", "3D visibility", views, mode, 119,
      s -> view(state, scene, s)),
      menu("wall", "Wall", walls, w == null ? "" : w.id, 150, s -> {
        if (s == "") return;
        _ = scene.select("hxon:" + s);
        if (mode == "Isolate") view(state, scene, "Isolate");
      })]);
    rows.push([
      // The selected wall's own profile and spacing are among its properties, under those names.
      menu("profile", "Stud profile for new framing", choices([for (p in SteelPreset.studs()) p.profile]), profile, 131,
        s -> profile = s),
      menu("spacing", "Stud spacing for new framing in mm", choices(["300", "400", "450", "600"]), '${spacing}', 82,
        s -> spacing = app.core.ui.DraftInput.integer(s).unwrapOr(400)),
      btn("mark", w != null && batch.contains(w.id) ? "Unmark" : "Mark", () -> mark(state, scene)),
      btn("frame", batch.length == 0 ? "Frame wall" : "Frame " + batch.length, () -> frameWalls(state, scene))
    ]);
    if (systems.length == 0) {
      rows.push([btn("starter-systems", "Add interior and exterior systems",
        () -> state.create(SteelTemplates.addStarters(state.plan)))]);
    } else {
      final options = [SelectOption<String>("pick", "Choose system", "")];
      for (s in systems) options.push(SelectOption<String>(s.id, s.name + " #" + s.id, s.id));
      final chosen = systems.exists(s -> s.id == systemId) ? systemId : "";
      final actions = [menu("system", "Wall framing system", options, chosen, 198, s -> systemId = s)];
      if (chosen != "") {
        actions.push(btn("apply-system",
          batch.length == 0 ? "Apply system" : "Apply to " + batch.length,
          () -> applySystem(state, scene)));
      }
      rows.push(actions);
      rows.push([btn("auto", "Auto frame", () -> automatic = true)]);
    }
    if (w != null && framed) {
      rows.push([
        Keyed("system-name", TextField(systemName, s -> systemName = s, field(173), "New system name",
          placeholder: "New system name")),
        btn("save-system", "Save system", () -> saveSystem(state, scene))
      ]);
      if (systems.exists(s -> s.id == w.assembly.id)) {
        final current = state.plan;
        final host = w.id;
        final key = w.assembly.id;
        rows.push([label("linked-system", w.assembly.label + " #" + key)]);
        rows.push([btn("reset-system", "Reset wall", () -> {
          if (state.plan == current) state.create(SteelTemplates.apply(current, [host], key));
        })]);
      }
    }
    final frame = FramingBimCapability.resolved(state.geometry);
    final run = frame?.walls?.find(r -> r.wall.id == ArchitectureGeometry.sourceId(selected));
    if (run != null) {
      final host = run.wall.id;
      final parts = [SelectOption<String>("host", "Wall properties", "hxon:" + host)];
      for (e in run.schedule) {
        final key = e.member.component.id;
        parts.push(SelectOption<String>(key, e.member.mark() + " / " + e.member.component.label,
          "hxon:" + host + ":derived:" + key));
      }
      final m = run.schedule.find(e -> selected == "hxon:" + host + ":derived:" + e.member.component.id)?.member;
      // Without an option of its own a fastener or a board would show as the wall, which could then not be chosen.
      final other = m == null && selected != "hxon:" + host ? scene.sceneObject(selected) : null;
      if (other != null) parts.push(SelectOption<String>("selected", other.label, selected));
      final tools = [menu("member", "Wall member", parts, selected, 164, s -> {
        if (s.contains(":derived:") && !scene.isVisible(s)) view(state, scene, "Steel");
        _ = scene.select(s);
      })];
      if (m != null && m.role == "stud" && m.bayEnd != "") {
        final current = state.plan;
        final member = m.component.id;
        final end = m.bayEnd;
        final start = Math.round(m.component.along + run.wall.startTrim);
        function nudge(delta:Int):Void {
          if (state.plan == current) state.create(SteelEdit.move(current, host, member, end, start + delta));
        }
        tools.push(btn("left", "−25", () -> nudge(-25), "Move stud 25 mm toward the wall start"));
        tools.push(btn("right", "+25", () -> nudge(25), "Move stud 25 mm toward the wall end"));
        if (run.wall.studOverrides.exists(o -> o.member == member)) {
          tools.push(btn("reset", "Reset stud", () -> {
            if (state.plan == current) state.create(SteelEdit.reset(current, host, member));
          }));
        }
      }
      rows.push(tools);
      final pins = connections(state, selected);
      final navigation:Array<Keyed> = [];
      if (pins.length > 0) {
        final options = [SelectOption<String>("pick", pins.length + " connections", "")];
        for (key in pins) {
          final rest = key.removePrefix(host);
          final label = rest == "" ? "" : rest.slice(rest.indexAfter(rest.startIndex()));
          options.push(SelectOption<String>(key, label, key));
        }
        navigation.push(menu("pins", "Locate fastener", options, "", 160, s -> {
          if (s != "") locate(state, scene, s);
        }));
      }
      if (selected.contains(":derived:") && m == null) {
        final links = mates(state, selected);
        if (links.length > 0) {
          final options = [SelectOption<String>("pick", "Connected members", "")];
          for (key in links) options.push(SelectOption<String>(key, key, key));
          navigation.push(menu("mates", "Connected members", options, "", 180, s -> {
            if (s != "") locate(state, scene, s);
          }));
        }
      }
      if (navigation.length > 0) rows.push(navigation);
    }
    if (exports.length > 0) rows.push(exports);
    return rows;
  }
}

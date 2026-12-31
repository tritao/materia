import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.PluginUi;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.ProgressBar;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.controls.StatusBadge;
import haxeon.ui.widgets.controls.StatusBadge.StatusTone;
import haxeon.ui.widgets.controls.Tabs;
import haxeon.ui.widgets.controls.Tabs.TabItem;
import haxeon.ui.widgets.controls.Tabs.TabsSelectionMode;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.EditorHost;
import materia.EditorHost.SetViewportOverlaysPrimitivesInputItem;

/**
 * Starter authoring extension demonstrating:
 * - Atomic staged undo batches (`beginSceneEditBatch` -> `createObject`/`setObject*` -> `commitSceneEditBatch`)
 * - Declarative 3D viewport footprint previews (`setViewportOverlays` / `clearViewportOverlays`)
 * - Rich standard `haxeon.ui` widgets (`ScrollView`, `Tabs`, `StatusBadge`, `ProgressBar`, `Slider`, `TextField`, `Select`, `Button`)
 */
class ArrayBuilderState {
  public static inline final GROUP_KEY = "example.array.group";
  public static inline final GROUP_VALUE = "array-builder";
  public static var activeTab:String = "build";
  public static var prefix:String = "Bay";
  public static var count:Int = 3;
  public static var spacing:Float = 2.0;
  public static var colorPreset:String = "blue";
  public static var previewActive:Bool = false;
}

function presetColor():{r:Float, g:Float, b:Float} {
  return switch ArrayBuilderState.colorPreset {
    case "amber": {r: 0.92, g: 0.58, b: 0.16};
    case "emerald": {r: 0.18, g: 0.72, b: 0.45};
    default: {r: 0.22, g: 0.56, b: 0.92};
  };
}

function buildPreviewOverlays():Array<SetViewportOverlaysPrimitivesInputItem> {
  final c = presetColor();
  final overlays:Array<SetViewportOverlaysPrimitivesInputItem> = [];
  for (i in 0...ArrayBuilderState.count) {
    final x = i * ArrayBuilderState.spacing;
    overlays.push({
      kind: "box",
      x: x,
      y: 0.0,
      z: 0.0,
      x2: 1.2,
      y2: 0.8,
      z2: 0.2,
      label: ArrayBuilderState.prefix + " " + (i + 1),
      red: c.r,
      green: c.g,
      blue: c.b,
      alpha: 0.95,
      thickness: 2.0
    });
  }
  final totalSpan = Math.max(0.0, (ArrayBuilderState.count - 1) * ArrayBuilderState.spacing);
  overlays.push({
    kind: "line",
    x: 0.0,
    y: -0.7,
    z: 0.0,
    x2: totalSpan,
    y2: -0.7,
    z2: 0.0,
    label: "Span " + Math.round(totalSpan * 10.0) / 10.0 + "m",
    red: 1.0,
    green: 0.82,
    blue: 0.24,
    alpha: 1.0,
    thickness: 2.0
  });
  return overlays;
}

function previewFootprint():String {
  _ = EditorHost.setViewportOverlays(buildPreviewOverlays());
  ArrayBuilderState.previewActive = true;
  _ = EditorHost.log("Array Builder: previewing " + ArrayBuilderState.count + " items");
  return "ok";
}

function clearPreview():String {
  _ = EditorHost.clearViewportOverlays();
  ArrayBuilderState.previewActive = false;
  return "ok";
}

function buildArray():String {
  final c = presetColor();
  final labelPrefix = ArrayBuilderState.prefix.trim().isEmpty() ? "Bay" : ArrayBuilderState.prefix.trim();
  _ = EditorHost.beginSceneEditBatch("Build " + ArrayBuilderState.count + "x " + labelPrefix + " Array");
  for (i in 0...ArrayBuilderState.count) {
    final x = i * ArrayBuilderState.spacing;
    final id = EditorHost.createObject("rectangle", labelPrefix + " " + (i + 1), x, 0.0, 0.0);
    _ = EditorHost.setObjectDimensions(id, 1.2, 0.8, 0.2);
    _ = EditorHost.setObjectColor(id, c.r, c.g, c.b);
    _ = EditorHost.setObjectMetadata(id, ArrayBuilderState.GROUP_KEY, ArrayBuilderState.GROUP_VALUE);
  }
  final committed = EditorHost.commitSceneEditBatch();
  _ = EditorHost.clearViewportOverlays();
  ArrayBuilderState.previewActive = false;
  _ = EditorHost.log("Array Builder: created " + ArrayBuilderState.count + " objects (committed=" + committed + ")");
  return "ok";
}

function clearBuiltArray():String {
  final objects = EditorHost.listSceneObjects();
  final toDelete:Array<String> = [];
  for (obj in objects) {
    if (EditorHost.objectMetadata(obj.id, ArrayBuilderState.GROUP_KEY) == ArrayBuilderState.GROUP_VALUE) {
      toDelete.push(obj.id);
    }
  }
  if (toDelete.length == 0) {
    _ = EditorHost.log("Array Builder: no tagged array objects to remove");
    return "empty";
  }
  _ = EditorHost.beginSceneEditBatch("Clear Array (" + toDelete.length + ")");
  for (id in toDelete) _ = EditorHost.deleteObject(id);
  _ = EditorHost.commitSceneEditBatch();
  _ = EditorHost.log("Array Builder: removed " + toDelete.length + " objects");
  return "ok";
}

function renderPanel():String {
  final objects = EditorHost.listSceneObjects();
  var taggedCount = 0;
  for (obj in objects) {
    if (EditorHost.objectMetadata(obj.id, ArrayBuilderState.GROUP_KEY) == ArrayBuilderState.GROUP_VALUE) {
      taggedCount++;
    }
  }
  final ratio = objects.length == 0 ? 0.0 : taggedCount / objects.length;

  final buildTab = Column([Keyed("prefix", TextField(ArrayBuilderState.prefix, onChange: next -> {
    ArrayBuilderState.prefix = next;
    if (ArrayBuilderState.previewActive) _ = previewFootprint();
  }, label: "Label Prefix", placeholder: "Bay")),
    Keyed("count-lbl", Text("Count: " + ArrayBuilderState.count)),
    Keyed("count", Slider("Array Count", ArrayBuilderState.count, 1.0, 8.0, 1.0, onChange: next -> {
    ArrayBuilderState.count = Math.max(1.0, Math.min(8.0, Math.round(next))).toInt();
    if (ArrayBuilderState.previewActive) _ = previewFootprint();
  })),
    Keyed("spacing-lbl", Text("Spacing X: " + Math.round(ArrayBuilderState.spacing * 10.0) / 10.0 + " m")),
    Keyed("spacing", Slider("Spacing X", ArrayBuilderState.spacing, 1.4, 5.0, 0.2, onChange: next -> {
    ArrayBuilderState.spacing = next;
    if (ArrayBuilderState.previewActive) _ = previewFootprint();
  })),
    Keyed("color", Select([
      SelectOption("blue", "Steel Blue", "blue"),
      SelectOption("amber", "Safety Amber", "amber"),
      SelectOption("emerald", "Anodized Emerald", "emerald")
    ], ArrayBuilderState.colorPreset, onChange: next -> {
    ArrayBuilderState.colorPreset = next;
    if (ArrayBuilderState.previewActive) _ = previewFootprint();
  }, accessibilityLabel: "Color Preset")),
    Keyed("div", Divider()),
    Keyed("actions-1", Row([Keyed("preview", Button("Preview 3D", onClick: () -> {
      _ = previewFootprint();
    })),
      Keyed("clear-preview", Button("Hide Preview", onClick: () -> {
    _ = clearPreview();
  }, enabled: ArrayBuilderState.previewActive))], LayoutStyle {childGap = 6.0})),
    Keyed("build", Button("Build Array (1 Undo)", onClick: () -> {
    _ = buildArray();
  }))], LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0});

  final statusTab = Column([Keyed("status-row", Row([
    Keyed("badge", StatusBadge(ArrayBuilderState.previewActive ? "Preview Active" : "Idle",
      ArrayBuilderState.previewActive ? StatusTone.Info : StatusTone.Success)),
    Keyed("summary", Text("Tagged: " + taggedCount + " / " + objects.length))
  ], LayoutStyle {childGap = 6.0})),
    Keyed("progress", ProgressBar(ratio, 0.0, 1.0, "Array share of scene")),
    Keyed("clear-built", Button("Clear Built Array (" + taggedCount + ")", onClick: () -> {
      _ = clearBuiltArray();
    }, enabled: taggedCount > 0))], LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0});

  return PluginUi.render(ScrollView(Column([Keyed("tabs", Tabs([
    TabItem("build", "Build", buildTab),
    TabItem("status", "Status", statusTab, badgeCount: taggedCount)
  ], ArrayBuilderState.activeTab, onChange: next -> {
    ArrayBuilderState.activeTab = next;
  }, selectionMode: TabsSelectionMode.Controlled))], LayoutStyle {
    width = LayoutAxis.grow(),
    childGap = 6.0,
    padding = Insets(8.0, 8.0, 8.0, 8.0)
  }), axis: ScrollAxis.Vertical, fillViewport: true), "example-array-builder-panel");
}

function main():Void {}

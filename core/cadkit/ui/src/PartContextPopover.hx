package cadkit.ui;

import app.core.editor.viewport.ViewportOverlayCard;
import app.core.workbench.Workbench.WorkbenchHost;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Descriptor of one contextual direct-modeling action shown when a 3D face or edge is picked. */
typedef PartContextAction = {
  final id:String;
  final label:String;
  final primary:Bool;
}

/**
 * Floating bottom-center 3D viewport contextual action bar for `.part.hxon` face & edge picks.
 * Mirrors SolidCraft/Onshape direct-modeling workflow: pick a planar face -> Sketch / Hole / Offset Plane / Shell / Draft;
 * pick an edge -> Fillet / Chamfer / Sweep.
 */
class PartContextPopover {
  /** Compute the contextual actions applicable to the current face or edge selection on `scene`. */
  public static function describe(scene:CadPartSceneSurface):Null<{title:String, actions:Array<PartContextAction>}> {
    final part = scene.activePart();
    if (part == null || part.editingSketch || part.editingFeature || part.pickingReference || part.pickingEdges) {
      return null;
    }

    // Edge pick takes priority when an explicit CAD edge is selected.
    final edgeIndex = scene.selectedCadEdgeIndex;
    if (edgeIndex >= 0) {
      final actions:Array<PartContextAction> = [
        {id: "fillet", label: "Fillet", primary: true},
        {id: "chamfer", label: "Chamfer", primary: false}
      ];
      if (part.hasSweepEdge() && part.canAddSolid("sweep")) {
        actions.push({id: "sweep", label: "Sweep edge", primary: false});
      }
      return {title: 'Edge #$edgeIndex', actions: actions};
    }

    // Face pick on a `.part.hxon` solid.
    final face = scene.pickedFaceInfo();
    if (face != null && face.index >= 0) {
      final actions:Array<PartContextAction> = [];
      final canSketch = scene.canCreateFaceSketch();
      if (canSketch) actions.push({id: "sketch-on-face", label: "Sketch on face", primary: true});
      if (canSketch && face.pointMm != null) actions.push({id: "hole", label: "Hole", primary: false});
      if (canSketch) actions.push({id: "offset-plane", label: "+ Offset plane", primary: false});
      if (part.canAddSolid("shell")) actions.push({id: "shell", label: "Shell", primary: false});
      if (part.canAddSolid("draft")) actions.push({id: "draft", label: "Draft", primary: false});
      if (actions.length == 0) return null;
      return {title: 'Face #${face.index}', actions: actions};
    }

    return null;
  }

  /** Execute one contextual action by id against `scene`'s open `.part.hxon` project. */
  public static function execute(scene:CadPartSceneSurface, actionId:String):Bool {
    final part = scene.activePart();
    if (part == null) return false;
    return switch actionId {
      case "sketch-on-face":
        scene.createFaceSketch();
        part.editingSketch;
      case "hole":
        part.beginHole();
        part.editingFeature;
      case "offset-plane":
        final idx = scene.pickedFaceInfo()?.index ?? -1;
        if (idx < 0) false else switch part.addFaceDatumPlane(idx, 10.0) {
          case Ok(_):
            part.report("");
            true;
          case Err(reason):
            part.report(reason);
            false;
        };
      case "fillet":
        final idx = scene.selectedCadEdgeIndex;
        idx >= 0 && part.beginEdgeFeature("fillet", idx);
      case "chamfer":
        final idx = scene.selectedCadEdgeIndex;
        idx >= 0 && part.beginEdgeFeature("chamfer", idx);
      case "shell" | "draft" | "sweep":
        part.beginSolid(actionId);
        part.editingFeature;
      default:
        false;
    };
  }

  /** Build the floating viewport overlay layer when a face or edge is selected, or null otherwise. */
  public static function buildLayer(host:WorkbenchHost, scene:CadPartSceneSurface):Null<View> {
    if (host.isDocumentBlocked() || host.isSimulationActive()) return null;
    final info = describe(scene);
    if (info == null || info.actions.length == 0) return null;
    final tokens = host.themeTokens();
    final rowStyle = LayoutStyle {
      childGap = 6.0,
      rowGap = 4.0,
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap
    };
    final items:Array<Keyed> = [
      Keyed("ctx-label", Text(info.title, null, tokens.textSecondary))
    ];
    for (act in info.actions) {
      final id = act.id;
      items.push(Keyed("ctx-" + id, Button(act.label, null, () -> {
        _ = execute(scene, id);
        host.invalidateView();
      }, true, act.primary ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    final card = ViewportOverlayCard.card([Keyed("ctx-row", Row(items, rowStyle))], tokens,
      LayoutAxis.fit(0.0, 560.0), Insets(10.0, 6.0, 10.0, 6.0), 8.0, 1.0, 1.0);
    return ViewportOverlayCard.cornerLayer("part-context-popover", card, LayoutAlignmentX.Center,
      LayoutDistribution.End);
  }
}

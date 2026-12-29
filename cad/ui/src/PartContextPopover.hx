package materia.cad.ui;

import app.core.editor.viewport.ViewportOverlayCard;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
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

/** Descriptor of one contextual direct-modeling action shown when a 3D face, edge, or datum plane is picked. */
typedef PartContextAction = {
  final id:String;
  final label:String;
  final primary:Bool;
  /** Keyboard hint shown after the label. */
  final ?shortcut:String;
}

/**
 * Floating bottom-center 3D viewport contextual action bar for `.part.hxon` topology & datum picks.
 * Surface-aware direct-modeling actions:
 * - Planar face -> Push / Pull / Offset face / Stretch Face / Delete Face / Full-Round Fillet / Sketch on face / Hole / Split body / Mirror body / Add Rib / + Offset plane /
 *   (+ Sheet Flange / Hem / Jog on a wall-side face) / Shell / Draft
 * - Bend face between two flanges -> Corner Relief
 * - Cylindrical or conical face -> Thread (auto ISO coarse pitch) / Coaxial Hole
 * - Edge -> (+ Sheet Flange / Hem / Jog, Corner Relief on sheet-metal parts) / Fillet / Chamfer / Variable Fillet /
 *   Sweep edge
 * - Cylindrical face also -> Delete Face
 * - Datum plane -> Sketch on plane / Split body / Mirror body
 * - Open push/pull, face offset, face stretch, variable fillet or face lettering -> its distance, 1 mm steps, Flip, Through cut, Apply and Cancel
 */
class PartContextPopover {
  /** Compute the contextual actions applicable to the current face, edge, or datum-plane selection on `scene`. */
  public static function describe(scene:CadPartSceneSurface):Null<{title:String, actions:Array<PartContextAction>}> {
    final part = scene.activePart();
    final live = part == null ? null : describeLive(part);
    if (live != null) return live;
    if (part == null || part.editingSketch || part.editingFeature || part.pickingReference || part.pickingEdges) {
      return null;
    }

    // 1. Edge pick takes priority when an explicit CAD edge is selected.
    final edgeIndex = scene.selectedCadEdgeIndex;
    if (edgeIndex >= 0) {
      final isSheetEdge = part.isSheetPart && !part.sheetFlatView && part.canBeginSheetFlange(edgeIndex);
      final actions:Array<PartContextAction> = [];
      if (isSheetEdge) {
        actions.push({id: "sheet-flange", label: "+ Sheet Flange", primary: true});
        actions.push({id: "sheet-hem", label: "+ Sheet Hem", primary: false});
        actions.push({id: "sheet-jog", label: "+ Sheet Jog", primary: false});
      }
      if (part.canBeginSheetCorner(edgeIndex)) {
        actions.push({id: "sheet-corner", label: "Corner Relief", primary: false});
      }
      actions.push({id: "fillet", label: "Fillet", primary: !isSheetEdge});
      actions.push({id: "chamfer", label: "Chamfer", primary: false});
      if (part.hasSolid) actions.push({id: "variable-fillet", label: "Variable Fillet", primary: false});
      if (part.hasSweepEdge() && part.canAddSolid("sweep")) {
        actions.push({id: "sweep", label: "Sweep edge", primary: false});
      }
      return {title: 'Edge #$edgeIndex', actions: actions};
    }

    // 2. Face pick on a `.part.hxon` solid (surface-aware: cylindrical/conical vs planar).
    final face = scene.pickedFaceInfo();
    if (face != null && face.index >= 0) {
      if (part.canBeginSheetCorner(-1)) {
        return {
          title: 'Bend face #${face.index}',
          actions: [
            {id: "sheet-corner", label: "Corner Relief", primary: true}
          ]
        };
      }
      final cyl = part.pickedCylinderInfo(face.index);
      if (cyl != null) {
        final iso = PartThreadDraft.inferIsoMetric(cyl.diameterMm, cyl.isInternal);
        final actions:Array<PartContextAction> = [
          {id: "thread", label: 'Thread ${iso.designation}', primary: true}
        ];
        if (part.canBeginCoaxialHole(face.index)) {
          actions.push({id: "coaxial-hole", label: "Coaxial Hole", primary: false});
        }
        if (part.solidFacePicked) actions.push({id: "delete-face", label: "Delete Face", primary: false});
        final kindLabel = cyl.isInternal ? "Bore" : "Shaft";
        return {title: '$kindLabel Ø${formatNum(cyl.diameterMm)}mm', actions: actions};
      }

      final actions:Array<PartContextAction> = [];
      final canSketch = scene.canCreateFaceSketch();
      final canPull = canSketch && part.hasSolid;
      if (canPull) {
        actions.push({id: "push-pull", label: "Push / Pull", primary: true, shortcut: "P"});
        actions.push({id: "offset-face", label: "Offset face", primary: false, shortcut: "F"});
      }
      if (canPull) actions.push({id: "stretch-face", label: "Stretch Face", primary: false});
      if (canPull) actions.push({id: "emboss-text", label: "Emboss / Engrave Text", primary: false});
      if (part.solidFacePicked) actions.push({id: "delete-face", label: "Delete Face", primary: false});
      if (part.fullRoundPicked) actions.push({id: "full-round", label: "Full-Round Fillet", primary: false});
      if (canSketch) actions.push({id: "sketch-on-face", label: "Sketch on face", primary: !canPull});
      if (canSketch && face.pointMm != null) actions.push({id: "hole", label: "Hole", primary: false});
      if (canSketch && part.hasSolid) {
        actions.push({id: "split", label: "Split body", primary: false});
        actions.push({id: "mirror", label: "Mirror body", primary: false});
        actions.push({id: "rib", label: "Add Rib", primary: false});
      }
      if (canSketch) actions.push({id: "offset-plane", label: "+ Offset plane", primary: false});
      if (part.isSheetPart && !part.sheetFlatView && part.canBeginSheetFlange(-1)) {
        actions.push({id: "sheet-flange", label: "+ Sheet Flange", primary: false});
        actions.push({id: "sheet-hem", label: "+ Sheet Hem", primary: false});
        actions.push({id: "sheet-jog", label: "+ Sheet Jog", primary: false});
      }
      if (part.canAddSolid("shell")) actions.push({id: "shell", label: "Shell", primary: false});
      if (part.canAddSolid("draft")) actions.push({id: "draft", label: "Draft", primary: false});
      if (actions.length == 0) return null;
      return {title: 'Face #${face.index}', actions: actions};
    }

    // 3. Datum plane selection (`datumPlane` block).
    final datumId = selectedDatumId(part);
    if (datumId != null) {
      final datumNode = part.datumPlanes().find(d -> d.id == datumId);
      final title = datumNode != null && datumNode.label != "" ? datumNode.label : 'Plane #$datumId';
      final actions:Array<PartContextAction> = [
        {id: "sketch-on-plane", label: "Sketch on plane", primary: true}
      ];
      if (part.hasSolid) {
        actions.push({id: "split", label: "Split body", primary: false});
        actions.push({id: "mirror", label: "Mirror body", primary: false});
      }
      return {title: title, actions: actions};
    }

    return null;
  }

  /** The controls of an open push/pull or face offset, or null when neither is open. */
  static function describeLive(part:HxonPartProject):Null<{title:String, actions:Array<PartContextAction>}> {
    final pull = part.pushPullDraft;
    final offset = part.faceOffsetDraft;
    final brep = part.featureDraft?.brep;
    final emboss = part.embossDraft;
    if (pull == null && offset == null && brep == null && emboss == null) return null;
    final step = emboss == null ? "1 mm" : "0.1 mm";
    final actions:Array<PartContextAction> = [
      {id: "live-decrease", label: "−" + step, primary: false},
      {id: "live-increase", label: "+" + step, primary: false}
    ];
    if (brep == null || brep.signed) actions.push({id: "live-flip", label: "Flip", primary: false});
    if (pull != null && pull.face.profile.oppositeFaceDistanceMm != null)
      actions.push({id: "live-through", label: "Through cut", primary: false});
    actions.push({id: "live-apply", label: "Apply", primary: true});
    actions.push({id: "live-cancel", label: "Cancel", primary: false});
    return {title: liveStatus(part) ?? "", actions: actions};
  }

  /** What an open push/pull or face offset does now, such as `Push/Pull +12.5 mm (Pad)`; null for any other draft. */
  public static function liveStatus(part:HxonPartProject):Null<String> {
    final pull = part.pushPullDraft;
    if (pull != null) {
      final mm = pull.signedDistanceMm;
      final does = if (pull.throughAll) "Through Cut" else if (mm > 0.0) "Pad" else if (mm < 0.0) "Pocket" else "";
      final flush = pull.snapCue == null || pull.throughAll ? "" : ", " + pull.snapCue;
      return "Push/Pull " + PartDraftFields.signedText(mm) + (does == "" ? "" : ' ($does$flush)');
    }
    final emboss = part.embossDraft;
    if (emboss != null) {
      final depth = emboss.signedDepthMm;
      return (depth < 0.0 ? "Engrave " : "Emboss ") + PartDraftFields.signedText(depth);
    }
    final brep = part.featureDraft?.brep;
    if (brep != null) return brep.status();
    final offset = part.faceOffsetDraft;
    if (offset == null) return null;
    final cue = offset.snapCue;
    return "Face Offset " + PartDraftFields.signedText(offset.signedOffsetMm) + (cue == null ? "" : ' ($cue)');
  }

  static function stepLive(part:HxonPartProject, deltaMm:Float):Bool {
    part.pushPullDraft?.setDistance((part.pushPullDraft?.signedDistanceMm ?? 0.0) + deltaMm);
    _ = part.faceOffsetDraft?.setOffset((part.faceOffsetDraft?.signedOffsetMm ?? 0.0) + deltaMm);
    part.featureDraft?.brep?.step(deltaMm);
    part.embossDraft?.setDepth((part.embossDraft?.signedDepthMm ?? 0.0) + deltaMm * 0.1);
    return previewOnce(part);
  }

  /** Shows a change made by a click at once on Manifold, and exactly on the next frame. */
  static function previewOnce(part:HxonPartProject):Bool {
    final shown = part.previewFeatureFast();
    if (shown) part.featureDraft?.queue(0.0);
    return shown;
  }

  /** Execute one contextual action by id against `scene`'s open `.part.hxon` project. */
  public static function execute(scene:CadPartSceneSurface, actionId:String):Bool {
    final part = scene.activePart();
    if (part == null) return false;
    return switch actionId {
      case "sketch-on-face":
        scene.createFaceSketch();
        part.editingSketch;
      case "push-pull":
        part.beginPushPull();
      case "offset-face":
        part.beginFaceOffset();
      case "stretch-face":
        part.beginStretchFace();
      case "delete-face":
        part.deleteFace();
      case "emboss-text":
        part.beginEmbossText();
      case "full-round":
        part.fullRoundFillet();
      case "variable-fillet":
        part.beginVariableFillet(scene.selectedCadEdgeIndex);
      case "live-decrease":
        stepLive(part, -1.0);
      case "live-increase":
        stepLive(part, 1.0);
      case "live-flip":
        part.pushPullDraft?.flip();
        part.faceOffsetDraft?.flip();
        part.featureDraft?.brep?.flip();
        part.embossDraft?.flip();
        previewOnce(part);
      case "live-through":
        part.pushPullDraft?.cutThrough() == true && previewOnce(part);
      case "live-apply":
        part.applyFeature().isOk();
      case "live-cancel":
        part.cancelFeature();
        true;
      case "sketch-on-plane":
        final datumId = selectedDatumId(part);
        datumId != null && part.beginDatumPlaneSketch(datumId);
      case "hole":
        part.beginHole();
        part.editingFeature;
      case "coaxial-hole":
        part.beginCoaxialHole();
        part.editingFeature;
      case "split":
        if (scene.pickedFaceInfo() != null && part.flatFacePicked) {
          part.beginFaceSplit();
        } else {
          final datumId = selectedDatumId(part);
          if (datumId != null) _ = part.beginDatumPlaneSplit(datumId);
        }
        part.editingFeature;
      case "mirror":
        final datumId = selectedDatumId(part);
        if (scene.pickedFaceInfo() != null && part.flatFacePicked) part.beginFaceMirror();
        else datumId != null && part.beginDatumPlaneMirror(datumId);
      case "rib":
        part.beginRib();
      case "sheet-hem":
        part.beginSheetHem();
      case "sheet-jog":
        part.beginSheetJog();
      case "sheet-corner":
        part.beginSheetCorner();
      case "thread":
        part.beginThread();
        part.editingFeature;
      case "sheet-flange":
        part.beginSheetFlange();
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

  /** Build the floating viewport overlay layer when a face, edge, or datum plane is selected, or null otherwise. */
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
      items.push(Keyed("ctx-" + id,
        Button(act.shortcut == null ? act.label : '${act.label}  ${act.shortcut}', null, () -> {
          _ = execute(scene, id);
          host.invalidateView();
        }, true, act.primary ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    final card = ViewportOverlayCard.card([Keyed("ctx-row", Row(items, rowStyle))], tokens,
      LayoutAxis.fit(0.0, 560.0), Insets(10.0, 6.0, 10.0, 6.0), 8.0, 1.0, 1.0);
    return ViewportOverlayCard.cornerLayer("part-context-popover", card, LayoutAlignmentX.Center,
      LayoutDistribution.End);
  }

  static function selectedDatumId(part:HxonPartProject):Null<String> {
    final doc = part.current.partDocument;
    if (doc == null) return null;
    final direct = part.selectedDatumPlaneId;
    if (direct != null && doc.datumPlane(direct) != null) return direct;
    final focused = part.focusedStep;
    if (focused != null && focused.kind == "datumPlane" && doc.datumPlane(focused.id) != null) return focused.id;
    return null;
  }

  static function formatNum(v:Float):String {
    final r = v.roundTo(2);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}

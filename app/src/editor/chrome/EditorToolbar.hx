package app.editor.chrome;

import app.Main.ReferenceEditorApp;
import app.editor.blueprint.BlueprintContextBar;
import app.editor.cad.PartContextPopover;
import app.editor.cad.PartTimeline;
import app.editor.machine.HobberScenePanel;
import app.editor.machine.MissionStatusView;
import app.editor.sketch.SketchPanel;
import app.editor.viewport.PresentationControls;
import app.editor.viewport.SceneControlsCard;
import app.ui.EditorMode;
import app.ui.EditorStyles;
import cadkit.scene.CadEdgeModes;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.TextLayout;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.style.StyleTarget;
import haxeon.ui.theme.TextRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** The 3D view's toolbar, and the controls laid over the view: angle, sketch tools, scene card and inspection camera. */
class EditorToolbar {
  /** The 3D view `content` under its toolbar, with its overlays, and the part timeline when there is one. */
  public static function viewportWithControls(app:ReferenceEditorApp, context:BuildContext, content:View,
      availableWidth:Float):View {
    var divider = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border);
    var canvas = new Stack(layers(app, content, availableWidth));
    var hobberControls = HobberScenePanel.build(app, availableWidth);
    var viewportRows:Array<Keyed> = [
      new Keyed("toolbar", toolbar(app, context, availableWidth)),
      new Keyed("divider", divider),
      new Keyed("canvas", new SizedBox(canvas, LayoutAxis.grow(), LayoutAxis.grow()))
    ];
    final part = app.scene.part;
    if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0) {
      viewportRows.push(new Keyed("part-timeline", PartTimeline.build(part,
        !part.editingFeature && !app.documents.blocked() && !app.simulation.isActive(), app.invalidateView)));
    }
    if (hobberControls != null) viewportRows.insert(1, new Keyed("machine-scenario", hobberControls));
    return new Column(viewportRows, ReferenceEditorApp.fillStyle());
  }

  /** Navigation, grid and display tools, which drop their labels and then their gaps as the view narrows. */
  static function toolbar(app:ReferenceEditorApp, context:BuildContext, availableWidth:Float):View {
    var simulate = app.mode == EditorMode.Simulate;
    var edgeLabel = CadEdgeModes.label(app.scene.cadEdgeMode);
    var spacing = app.gridSpacingLabel();
    var navigation = [
      {key: "frame", command: "scene.frame-selected", label: "Frame", icon: IconName.Inspect},
      {key: "fit-all", command: "scene.fit-all", label: "Fit", icon: IconName.WindowMaximize},
      {key: "reset", command: "scene.reset-perspective", label: "Reset", icon: IconName.Reset}
    ];
    var gridActions = [
      {key: "ortho", command: "scene.toggle-orthographic", label: "Ortho", icon: IconName.WindowRestore},
      {key: "grid", command: "scene.toggle-grid", label: "Grid", icon: IconName.Grid},
      {key: "snap", command: "scene.toggle-grid-snap", label: "Snap", icon: IconName.Magnet}
    ];

    var padding = 7.0, buttonGap = 4.0, controlGap = 4.0, barInset = 8.0;
    // A tool's label is styled under its button, as Button styles it.
    var toolButtonStyle = context.resolveStyle(new StyleTarget(Button.Kind, null,
      [EditorStyles.ToolbarButton]), null);
    var labelStyle = context.resolveStyle(Text.roleTarget(TextRole.Button), null,
      null, toolButtonStyle);
    var labelTextStyle = labelStyle.textStyle(), labelParagraphStyle = labelStyle.paragraphStyle();
    var labelLayout:Null<TextLayout> = null;
    function toolWidth(label:String, iconSize:Float, iconCount:Int = 1):Float {
      var labelWidth = 0.0;
      if (label != "") {
        if (context.fonts == null) {
          labelWidth = label.codePointCount() * labelTextStyle.fontSize;
        }
        else {
          var layout = labelLayout;
          if (layout == null) {
            layout = TextLayout.create(context.fonts, label, 100000.0,
              labelTextStyle, labelParagraphStyle);
            labelLayout = layout;
          } else {
            layout.setText(label);
          }
          labelWidth = layout.measure().width;
        }
      }
      var children = iconCount + (label == "" ? 0 : 1);
      return Math.ceil(labelWidth) + iconSize * iconCount + 2.0 * padding + (children - 1) * buttonGap;
    }
    // The menu behind it holds lighting, anti-aliasing and overlays as well as the spacing it shows.
    function optionsLabel(compact:Bool):String return compact ? "View" : "View · " + spacing + " m";
    var visibilityWidth = toolWidth("Visibility", 12.0, 2);
    function toolbarWidth(compact:Bool):Float {
      // Count the divider and three display controls, with room for the gap before the status.
      var controlCount = navigation.length + gridActions.length + 4 + (simulate ? 1 : 0);
      var width = 2.0 * barInset + 1.0 + controlCount * controlGap;
      for (tool in navigation.concat(gridActions)) width += toolWidth(compact ? "" : tool.label, 16.0);
      if (simulate) width += toolWidth(compact ? "" : "Camera", 16.0);
      width += toolWidth(optionsLabel(compact), 12.0);
      width += compact ? toolWidth("", 12.0, 2) : visibilityWidth;
      return width + toolWidth(compact ? "" : edgeLabel, 12.0);
    }
    var compact = availableWidth > 0.0 && availableWidth < toolbarWidth(false);
    var tiny = compact && availableWidth < toolbarWidth(true);
    // The tiny bar with "View" and both menu arrows needs 303 px; under that they go, so nothing is cut off.
    var cramped = tiny && availableWidth < 310.0;
    var triggerWidth = compact ? toolWidth("", 12.0, cramped ? 1 : 2) : visibilityWidth;
    labelLayout?.dispose();
    var toolStyle = new LayoutStyle {padding = new Insets(padding, 5.0, padding, 5.0), childGap = buttonGap};

    var options = new Button(cramped ? "" : optionsLabel(compact), toolStyle, null, null, ButtonVariant.Navigation,
      app.viewportOptionsVisible, [EditorStyles.ToolbarButton], cramped ? IconName.Sliders : null,
      cramped ? null : IconName.ChevronDown, null, null, null, null,
      Length.px(12.0),
      "View options, grid spacing " + spacing + " m", event -> {
        if (app.viewportOptionsVisible) {
          app.viewportOptionsVisible = false;
          app.invalidateView();
          return;
        }
        var bounds = app.menuTriggerBounds(event);
        app.viewportOptionsX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
        app.viewportOptionsY = Math.max(8.0, Math.min(app.viewportHeight - 245.0, bounds.y + bounds.height));
        app.viewportOptionsVisible = true;
        app.invalidateView();
      });
    var controls:Array<Keyed> = [];
    for (tool in navigation) {
      if (tiny && tool.key == "reset") continue;
      if (tool.key == "reset" && !compact) {
        // Its accessible name tells it from the simulation's Reset, which is on screen at the same time.
        controls.push(new Keyed(tool.key,
          new Button(tool.label, toolStyle, () -> _ = app.commands.execute(tool.command),
          (context.commandFlags(app.commands, tool.command) & 1) != 0, ButtonVariant.Navigation, null,
          [EditorStyles.ToolbarButton], tool.icon, accessibilityLabel: "Reset perspective view")));
        continue;
      }
      controls.push(new Keyed(tool.key,
        action(app, tool.command, tool.label, tool.icon, compact, toolStyle)));
    }
    if (simulate) {
      var cameraButton = new Button(compact ? "" : "Camera", toolStyle, app.openInspectionCamera, null,
        ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Radar, null, null, null, null, null,
        null, "Open inspection camera");
      controls.push(new Keyed("inspection-camera", compact
        ? new Tooltip(cameraButton, new Text("Inspection camera"), 0.0, 34.0)
        : cameraButton));
    }
    var groupDivider = new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0),
      app.appearance.theme.tokens.border);
    controls.push(new Keyed("group-divider", groupDivider));
    for (tool in gridActions) {
      controls.push(new Keyed(tool.key,
        action(app, tool.command, tool.label, tool.icon, compact, toolStyle)));
    }
    controls.push(new Keyed("options", compact
      ? new Tooltip(options, new Text("View options · grid " + spacing + " m"), 0.0, 34.0) : options));
    var visibilityLabel = compact ? "" : "Visibility";
    var visibilityStyle = toolStyle;
    visibilityStyle.width = LayoutAxis.fixed(triggerWidth);
    var visibility = new Button(visibilityLabel, visibilityStyle, null, null, ButtonVariant.Navigation,
      app.visibilityPopupVisible, [EditorStyles.ToolbarButton], IconName.Hierarchy,
      cramped ? null : IconName.ChevronDown, null, null, null, null, Length.px(12.0), "Component visibility", event -> {
        var bounds = app.menuTriggerBounds(event);
        app.visibilityPopupX = bounds.x;
        app.visibilityPopupY = bounds.y + bounds.height;
        app.viewportOptionsVisible = false;
        app.viewAngleMenuVisible = false;
        app.visibilityPopupVisible = !app.visibilityPopupVisible;
        app.invalidateView();
      });
    var visibilityTip:View = compact
      ? new Tooltip(visibility, new Text("Component visibility"),
      placement: TooltipPlacement.Below)
      : visibility;
    controls.push(new Keyed("visibility", visibilityTip));
    var edgeMode = new Button(compact ? "" : edgeLabel, toolStyle, () -> {
      app.scene.setCadEdgeMode(CadEdgeModes.next(app.scene.cadEdgeMode));
      app.invalidateView();
    }, null, ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Cube, null, null, null, null, null,
      Length.px(12.0), "CAD display: "
      + edgeLabel + ". Cycle Feature edges, All edges, Shaded.");
    controls.push(new Keyed("cad-edge-mode", compact
      ? new Tooltip(edgeMode, new Text("CAD display: " + edgeLabel), 0.0, 34.0) : edgeMode));

    // While a jointed part is dragged, say whether it follows the cursor and why.
    var dragMessage = app.perspectiveViewport?.assemblyDragMessage();
    var mateMessage = app.perspectiveViewport?.matePickMessage();
    var message:Null<String> = mateMessage ?? (dragMessage != null ? dragMessage
      : app.collisionSummary);
    if (message != null) {
      var status = new MiddleEllipsisText(message, false,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
        TextStyleOverride.foreground(app.appearance.theme.tokens.textSecondary)));
      var tip = new Tooltip(status, new Text(message),
        placement: TooltipPlacement.Below, fillAnchor: true,
        onlyWhenTruncated: true);
      controls.push(new Keyed("viewport-status", tip));
    }
    var barStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(38.0),
      childAlignY = LayoutAlignmentY.Center,
      childGap = tiny ? 2.0 : controlGap
    };
    var inset = tiny ? 4.0 : barInset;
    barStyle.padding = new Insets(inset, 4.0, inset, 4.0);
    barStyle.background = app.appearance.theme.tokens.surfaceRaised;
    return new Row(controls, barStyle);
  }

  static function viewAngleButton(app:ReferenceEditorApp):View {
    return new Button(app.perspectiveViewport == null ? "Perspective" : app.perspectiveViewport.viewAngleLabel(), null,
      null, null, ButtonVariant.Navigation, app.viewAngleMenuVisible, null, null, IconName.ChevronDown, null, null,
      null,
      null, null, "Choose perspective view angle", event -> {
        if (app.viewAngleMenuVisible) {
          app.viewAngleMenuVisible = false;
        } else {
          var bounds = app.menuTriggerBounds(event);
          app.viewAngleMenuX = Math.max(8.0, Math.min(app.viewportWidth - 190.0, bounds.x));
          app.viewAngleMenuY = Math.max(8.0, Math.min(app.viewportHeight - 155.0, bounds.y + bounds.height));
          app.viewAngleMenuVisible = true;
        }
        app.invalidateView();
      });
  }

  /** The 3D view and what is laid over it. */
  static function layers(app:ReferenceEditorApp, content:View, availableWidth:Float):Array<StackChild> {
    var layers = [
      new StackChild("scene", content, 0.0, 0.0, 0, LayoutAxis.grow(), LayoutAxis.grow()),
      new StackChild("view-angle", viewAngleButton(app), 10.0, 10.0, 1)
    ];
    var sketchCorner = SketchPanel.corner(app);
    var sketchStrip = SketchPanel.strip(app);
    if (sketchCorner != null || sketchStrip != null) {
      var hudItems:Array<Keyed> = [];
      if (sketchCorner != null) hudItems.push(new Keyed("sketch-corner", sketchCorner));
      if (sketchStrip != null) hudItems.push(new Keyed("sketch-strip", sketchStrip));
      var hudStyle = new LayoutStyle {width = LayoutAxis.stretch(), childGap = 6.0};
      layers.push(new StackChild("sketch-hud", new Column(hudItems, hudStyle), 10.0, 52.0, 2,
        LayoutAxis.fixed(Math.max(200.0, app.viewportWidth * 0.5))));
    }
    final partContext = PartContextPopover.buildLayer(app);
    if (partContext != null) {
      layers.push(new StackChild("part-context-popover", partContext, 0.0, 0.0, 3,
        LayoutAxis.grow(), LayoutAxis.grow(), false));
    } else {
      final bpContext = BlueprintContextBar.buildLayer(app);
      if (bpContext != null) {
        layers.push(new StackChild("blueprint-context-bar", bpContext, 0.0, 0.0, 3,
          LayoutAxis.grow(), LayoutAxis.grow(), false));
      }
    }
    var variantState = app.projectVariants.snapshot();
    var sceneControls:Array<Keyed> = [];
    var activeViewport = app.perspectiveViewport;
    if (activeViewport != null && activeViewport.presentation != null) {
      final controlsViewport = activeViewport;
      sceneControls.push(new Keyed("presentation",
        PresentationControls.build(controlsViewport,
        () -> app.invalidateView(),
        () -> app.saveViewportView(controlsViewport),
        () -> app.addPresentationStep(controlsViewport),
        () -> app.editPresentationOffset(controlsViewport))));
    }
    if (variantState.variants.length > 0 || variantState.error != null) {
      sceneControls.push(new Keyed("project",
        ProjectVariantView.build(app.projectVariants, app.appearance.theme.tokens, app.kinematicPreview != null,
        app.stopForVariants)));
    }
    if (app.missionController.hasWork()) {
      sceneControls.push(new Keyed("mission",
        MissionStatusView.build(app.missionController, app.appearance.theme.tokens, () -> {
          app.workspace.open("mission", app.workspace.isOpen("sensors") ? "sensors" : "inspector");
          app.workspace.activate("mission");
          app.invalidateView();
        })));
    }
    if (sceneControls.length > 0) {
      layers.push(new StackChild("project-controls",
        app.sceneCard.layer(sceneControls,
        SceneControlsCard.summary(app.perspectiveViewport != null && app.perspectiveViewport.presentation != null
        ? PresentationControls.lastViewLabel : null,
        SceneControlsCard.variantLabel(variantState.variants, variantState.selected)),
        app.simulation.isRunning(),
        availableWidth,
        () -> app.invalidateView(),
        app.appearance.theme.tokens),
        0,
        0,
        2,
        LayoutAxis.grow(),
        LayoutAxis.grow(),
        false));
    }
    if (app.mode == EditorMode.Simulate && app.inspectionCamera.overlay) {
      var cameraWidth = Math.min(480.0, Math.max(260.0, availableWidth > 0 ? availableWidth * 0.4 : 360));
      // The layer is as high as the 3D view, so the picture shrinks to end inside it. Around the picture the pointer
      // reaches the view.
      var cameraLayer = ReferenceEditorApp.fillStyle();
      cameraLayer.padding = new Insets(0, 54, 0, 10);
      var passThrough = new RootModifier();
      passThrough.hitTestSelf = false;
      layers.push(new StackChild("inspection-camera-overlay",
        passThrough.modify(new Column([new Keyed("camera", new SizedBox(app.inspectionCamera.build(app, true),
        LayoutAxis.grow(), LayoutAxis.grow(0, 320)))], cameraLayer)),
        Math.max(10, (availableWidth > 0 ? availableWidth : 400) - cameraWidth - 10),
        0,
        3,
        LayoutAxis.fixed(cameraWidth),
        LayoutAxis.grow()));
    }
    return layers;
  }

  /** A command's tool, which names itself and its shortcut on hover while it has no room for its label. */
  static function action(app:ReferenceEditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      style:LayoutStyle):View {
    var action = new CommandButton(commandId, app.commands, null, style, variant: ButtonVariant.Navigation,
      displayLabel: compact ? "" : label, leadingIcon: icon, classes: [EditorStyles.ToolbarButton]);
    return compact ? new Tooltip(action, new Text(label + EditorChrome.shortcutHint(app, commandId)), 0.0,
      34.0) : action;
  }
}

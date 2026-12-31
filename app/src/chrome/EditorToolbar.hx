package app.chrome;

import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import haxeon.ui.widgets.layout.Box;

import app.EditorApp;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.viewport.PresentationViewportController;
import app.viewport.SceneControlsCard;
import app.viewport.ViewportOrientationCube;
import app.viewport.ViewportOrientationCube.ViewportOrientationCubeWidget;
import app.viewport.ViewportShortcutStrip;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDistribution;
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
import materia.sim.ui.MissionStatusView;

/** The 3D view's toolbar, and the controls laid over the view: angle, sketch tools, scene card and inspection camera. */
class EditorToolbar {
  /** The 3D view `content` under its toolbar, with workbench headers, overlays, and footers. */
  public static function viewportWithControls(app:EditorApp, context:BuildContext, content:View,
      availableWidth:Float):View {
    final divider = Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border);
    final canvas = Stack(layers(app, content, availableWidth));
    final workbenches = app.session.workbenches();
    final viewportRows:Array<Keyed> = [
      Keyed("toolbar", toolbar(app, context, availableWidth))
    ];
    for (header in workbenches.collectViewportHeaders(app, availableWidth)) viewportRows.push(header);
    viewportRows.push(Keyed("divider", divider));
    viewportRows.push(Keyed("canvas", SizedBox(canvas, LayoutAxis.grow(), LayoutAxis.grow())));
    for (footer in workbenches.collectViewportFooters(app)) viewportRows.push(footer);
    final shortcutStrip = ViewportShortcutStrip.build(app, availableWidth);
    if (shortcutStrip != null) viewportRows.push(Keyed("viewport-shortcuts", shortcutStrip));
    return Column(viewportRows, EditorStyles.fillStyle());
  }

  /** Navigation, grid and display tools, which drop their labels and then their gaps as the view narrows. */
  static function toolbar(app:EditorApp, context:BuildContext, availableWidth:Float):View {
    final simulate = app.mode == EditorMode.Simulate;
    final modeling = SceneModelingSurfaces.existing(app.scene);
    final edgeLabel = modeling?.displayModeLabel() ?? "";
    final spacing = app.gridSpacingLabel();
    final navigation = [
      {key: "frame", command: "scene.frame-selected", label: "Frame", icon: IconName.Inspect},
      {key: "fit-all", command: "scene.fit-all", label: "Fit", icon: IconName.WindowMaximize},
      {key: "reset", command: "scene.reset-perspective", label: "Reset", icon: IconName.Reset}
    ];
    final gridActions = [
      {key: "ortho", command: "scene.toggle-orthographic", label: "Ortho", icon: IconName.WindowRestore},
      {key: "grid", command: "scene.toggle-grid", label: "Grid", icon: IconName.Grid},
      {key: "snap", command: "scene.toggle-grid-snap", label: "Snap", icon: IconName.Magnet}
    ];

    final padding = 7.0;
    final buttonGap = 4.0;
    final controlGap = 4.0;
    final barInset = 8.0;
    // A tool's label is styled under its button, as Button styles it.
    final toolButtonStyle = context.resolveStyle(StyleTarget(Button.Kind, null,
      [EditorStyles.ToolbarButton]), null);
    final labelStyle = context.resolveStyle(Text.roleTarget(TextRole.Button), null,
      null, toolButtonStyle);
    final labelTextStyle = labelStyle.textStyle();
    final labelParagraphStyle = labelStyle.paragraphStyle();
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
      final children = iconCount + (label == "" ? 0 : 1);
      return Math.ceil(labelWidth) + iconSize * iconCount + 2.0 * padding + (children - 1) * buttonGap;
    }
    // The menu behind it holds lighting, anti-aliasing and overlays as well as the spacing it shows.
    function optionsLabel(compact:Bool):String return compact ? "View" : "View · " + spacing + " m";
    final visibilityWidth = toolWidth("Visibility", 12.0, 2);
    function toolbarWidth(compact:Bool):Float {
      // Count the divider and three display controls, with room for the gap before the status.
      final controlCount = navigation.length + gridActions.length + 4 + (simulate ? 1 : 0);
      var width = 2.0 * barInset + 1.0 + controlCount * controlGap;
      for (tool in navigation.concat(gridActions)) width += toolWidth(compact ? "" : tool.label, 16.0);
      if (simulate) width += toolWidth(compact ? "" : "Camera", 16.0);
      width += toolWidth(optionsLabel(compact), 12.0);
      width += compact ? toolWidth("", 12.0, 2) : visibilityWidth;
      return width + toolWidth(compact ? "" : edgeLabel, 12.0);
    }
    final compact = availableWidth > 0.0 && availableWidth < toolbarWidth(false);
    final tiny = compact && availableWidth < toolbarWidth(true);
    // The tiny bar with "View" and both menu arrows needs 303 px; under that they go, so nothing is cut off.
    final cramped = tiny && availableWidth < 310.0;
    final toolPadding = cramped ? 3.0 : padding;
    final triggerWidth = if (!compact) {
      visibilityWidth;
    } else if (cramped) {
      12.0 + 2.0 * toolPadding;
    } else {
      toolWidth("", 12.0, 2);
    };
    labelLayout?.dispose();
    final toolStyle = LayoutStyle {padding = Insets(toolPadding, 5.0, toolPadding, 5.0), childGap = buttonGap};

    final options = Button(cramped ? "" : optionsLabel(compact), toolStyle, null, null, ButtonVariant.Navigation,
      app.chrome.viewportOptionsVisible, [EditorStyles.ToolbarButton], cramped ? IconName.Sliders : null,
      cramped ? null : IconName.ChevronDown, null, null, null, null,
      Length.px(12.0),
      "View options, grid spacing " + spacing + " m", event -> {
        if (app.chrome.viewportOptionsVisible) {
          app.chrome.viewportOptionsVisible = false;
          app.invalidateView();
          return;
        }
        final bounds = app.menuTriggerBounds(event);
        app.chrome.viewportOptionsX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
        app.chrome.viewportOptionsY = Math.max(8.0, Math.min(app.viewportHeight - 245.0, bounds.y + bounds.height));
        app.chrome.viewportOptionsVisible = true;
        app.invalidateView();
      });
    final controls:Array<Keyed> = [];
    for (tool in navigation) {
      if (tiny && tool.key == "reset") continue;
      if (tool.key == "reset" && !compact) {
        // Its accessible name tells it from the simulation's Reset, which is on screen at the same time.
        controls.push(Keyed(tool.key,
          Button(tool.label, toolStyle, () -> _ = app.commands.execute(tool.command),
          (context.commandFlags(app.commands, tool.command) & 1) != 0, ButtonVariant.Navigation, null,
          [EditorStyles.ToolbarButton], tool.icon, accessibilityLabel: "Reset perspective view")));
        continue;
      }
      controls.push(Keyed(tool.key,
        action(app, tool.command, tool.label, tool.icon, compact, toolStyle)));
    }
    if (simulate) {
      final cameraButton = Button(compact ? "" : "Camera", toolStyle, app.openInspectionCamera, null,
        ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Radar, null, null, null, null, null,
        null, "Open inspection camera");
      controls.push(Keyed("inspection-camera", compact
        ? Tooltip(cameraButton, Text("Inspection camera"), 0.0, 34.0)
        : cameraButton));
    }
    final groupDivider = Box(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0),
      app.appearance.theme.tokens.border);
    controls.push(Keyed("group-divider", groupDivider));
    for (tool in gridActions) {
      controls.push(Keyed(tool.key,
        action(app, tool.command, tool.label, tool.icon, compact, toolStyle)));
    }
    controls.push(Keyed("options", compact
      ? Tooltip(options, Text("View options · grid " + spacing + " m"), 0.0, 34.0) : options));
    final visibilityLabel = compact ? "" : "Visibility";
    final visibilityStyle = toolStyle;
    visibilityStyle.width = LayoutAxis.fixed(triggerWidth);
    final visibility = Button(visibilityLabel, visibilityStyle, null, null, ButtonVariant.Navigation,
      app.chrome.visibilityPopupVisible, [EditorStyles.ToolbarButton], IconName.Hierarchy,
      cramped ? null : IconName.ChevronDown, null, null, null, null, Length.px(12.0), "Component visibility", event -> {
        final bounds = app.menuTriggerBounds(event);
        app.chrome.visibilityPopupX = bounds.x;
        app.chrome.visibilityPopupY = bounds.y + bounds.height;
        app.chrome.viewportOptionsVisible = false;
        app.chrome.viewAngleMenuVisible = false;
        app.chrome.visibilityPopupVisible = !app.chrome.visibilityPopupVisible;
        app.invalidateView();
      });
    final visibilityTip:View = compact
      ? Tooltip(visibility, Text("Component visibility"),
      placement: TooltipPlacement.Below)
      : visibility;
    controls.push(Keyed("visibility", visibilityTip));
    final edgeMode = Button(compact ? "" : edgeLabel, toolStyle, () -> {
      modeling?.cycleDisplayMode();
      app.invalidateView();
    }, null, ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Cube, null, null, null, null, null,
      Length.px(12.0), "CAD display: "
      + edgeLabel + ". Cycle Feature edges, All edges, Shaded.");
    controls.push(Keyed("cad-edge-mode", compact
      ? Tooltip(edgeMode, Text("CAD display: " + edgeLabel), 0.0, 34.0) : edgeMode));

    // While a jointed part is dragged, say whether it follows the cursor and why.
    final dragMessage = app.perspectiveViewport?.assemblyDragMessage();
    final mateMessage = app.perspectiveViewport?.matePickMessage();
    final message:Null<String> = mateMessage
      ?? (if (dragMessage != null) dragMessage else app.playback.collisionSummary());
    if (message != null) {
      final status = MiddleEllipsisText(message, false,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
        TextStyleOverride.foreground(app.appearance.theme.tokens.textSecondary)));
      final tip = Tooltip(status, Text(message),
        placement: TooltipPlacement.Below, fillAnchor: true,
        onlyWhenTruncated: true);
      controls.push(Keyed("viewport-status", tip));
    }
    final barStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(38.0),
      childAlignY = LayoutAlignmentY.Center,
      childGap = tiny ? 2.0 : controlGap
    };
    final inset = tiny ? 4.0 : barInset;
    barStyle.padding = Insets(inset, 4.0, inset, 4.0);
    barStyle.background = app.appearance.theme.tokens.surfaceRaised;
    return Row(controls, barStyle);
  }

  static function viewAngleButton(app:EditorApp):View {
    return Button(app.perspectiveViewport == null ? "Perspective" : app.perspectiveViewport.viewAngleLabel(), null,
      null, null, ButtonVariant.Navigation, app.chrome.viewAngleMenuVisible, null, null, IconName.ChevronDown, null,
      null,
      null,
      null, null, "Choose perspective view angle", event -> {
        if (app.chrome.viewAngleMenuVisible) {
          app.chrome.viewAngleMenuVisible = false;
        } else {
          final bounds = app.menuTriggerBounds(event);
          app.chrome.viewAngleMenuX = Math.max(8.0, Math.min(app.viewportWidth - 190.0, bounds.x));
          app.chrome.viewAngleMenuY = Math.max(8.0, Math.min(app.viewportHeight - 155.0, bounds.y + bounds.height));
          app.chrome.viewAngleMenuVisible = true;
        }
        app.invalidateView();
      });
  }

  /** The 3D view and its declarative 4-corner HUD overlay slots (topLeft, topRight, bottomLeft/bottomRight). */
  static function layers(app:EditorApp, content:View, availableWidth:Float):Array<StackChild> {
    final hudWidth = availableWidth > 0 ? availableWidth : app.viewportWidth;
    final layers = [
      StackChild("scene", content, 0.0, 0.0, 0, LayoutAxis.grow(), LayoutAxis.grow()),
      StackChild("view-angle", viewAngleButton(app), 10.0, 10.0, 1)
    ];
    final activeViewport = app.perspectiveViewport;
    if (activeViewport != null && !activeViewport.readOnly && !app.playback.isActive()
      && hudWidth >= ViewportOrientationCube.MIN_VIEWPORT_WIDTH) {
      final topRightRow = RootModifier {hitTestSelf = false}
        .modify(Row([Keyed("orientation-cube", ViewportOrientationCubeWidget(activeViewport))], LayoutStyle {
          width = LayoutAxis.grow(),
          height = LayoutAxis.fit(),
          padding = Insets(0.0, 10.0, 4.0, 0.0),
          childDistribution = LayoutDistribution.End
        }));
      layers.push(StackChild("top-right-hud", topRightRow, 0.0, 0.0, 1, LayoutAxis.grow(), LayoutAxis.fit(), false));
    }
    final workbenchLayers = app.session.workbenches().collectViewportHudLayers(app, hudWidth);
    for (layer in workbenchLayers) layers.push(layer);
    final variantState = app.projectVariants.snapshot();
    final sceneControls:Array<Keyed> = [];
    var presentationViewLabel:Null<String> = null;
    if (activeViewport != null && activeViewport.presentationHost.hasPresentation()) {
      final controlsViewport = activeViewport;
      final presentation = controlsViewport.presentationHost.buildControls(controlsViewport, {
        changed: () -> app.invalidateView(),
        save: () -> PresentationViewportController.saveView(app, controlsViewport),
        addStep: () -> PresentationViewportController.addStep(app, controlsViewport),
        editOffset: () -> PresentationViewportController.editOffset(app, controlsViewport)
      });
      presentationViewLabel = presentation.viewLabel;
      sceneControls.push(Keyed("presentation", presentation.view));
    }
    if (variantState.variants.length > 0 || variantState.error != null) {
      sceneControls.push(Keyed("project",
        ProjectVariantView.build(app.projectVariants, app.appearance.theme.tokens, app.playback.isPreviewOpen(),
        app.stopForVariants)));
    }
    if (app.missionController.hasWork()) {
      sceneControls.push(Keyed("mission",
        MissionStatusView.build(app.missionController, app.appearance.theme.tokens, () -> {
          app.workspace.open("mission", app.workspace.isOpen("sensors") ? "sensors" : "inspector");
          app.workspace.activate("mission");
          app.invalidateView();
        })));
    }
    if (sceneControls.length > 0) {
      layers.push(StackChild("project-controls",
        app.sceneCard.layer(sceneControls,
        SceneControlsCard.summary(presentationViewLabel,
        SceneControlsCard.variantLabel(variantState.variants, variantState.selected)),
        app.playback.isRunning(),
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
    return layers;
  }

  /** A command's tool, which names itself and its shortcut on hover while it has no room for its label. */
  static function action(app:EditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      style:LayoutStyle):View {
    final action = CommandButton(commandId, app.commands, null, style, variant: ButtonVariant.Navigation,
      displayLabel: compact ? "" : label, leadingIcon: icon, classes: [EditorStyles.ToolbarButton]);
    return compact ? Tooltip(action, Text(label + EditorChrome.shortcutHint(app, commandId)), 0.0,
      34.0) : action;
  }
}

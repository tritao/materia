package app.editor.machine;

import std.Observable;

import app.simulation.CncSessionProvider;
import app.simulation.MissionController;
import app.simulation.MissionStepPresentation;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.collections.ListView.ListViewItemMetadata;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import materia.project.SceneArtifact.SceneArtifactMission;
import spatialkit.Metres;
import spatialkit.Radians;

/** Mission monitor, with recovery from a failed step. Other execution stays on the shared simulation transport. */
class MissionPanel implements Observable {
  public static inline final ROW_HEIGHT = 32.0;
  final scroll = new ScrollController();
  final model = new MissionListModel();
  var source:Null<SceneArtifactMission>;
  var generation = -1;
  var selected = -1;
  var followed = -1;
  var lastOffset = 0.0;
  var following = true;
  /** What the last retry did, shown until the failure clears. */
  var retryNotice:Null<String> = null;

  public function new() {}

  /** Run before retained dependencies are checked; building only describes the current presentation. */
  public function update(controller:MissionController):Void {
    var mission = controller.currentMission(), nextGeneration = controller.generation();
    if (mission != source || generation != nextGeneration) {
      source = mission;
      generation = nextGeneration;
      selected = -1;
      followed = -1;
      following = true;
      retryNotice = null;
      scroll.jumpTo(0, 0);
      lastOffset = scroll.offsetY;
    }
    if (retryNotice != null) {
      var status = controller.status();
      if (status == null || status.progress.failure == null) retryNotice = null;
    }
    var active = controller.activeStep();
    if (following && Math.abs(scroll.offsetY - lastOffset) > 0.5) {
      following = false;
      controller.requestRefresh();
    }
    if (following && active >= 0 && active != followed) {
      scroll.jumpTo(0, Math.max(0, (active - 2) * ROW_HEIGHT));
      followed = active;
    }
    lastOffset = scroll.offsetY;
    model.show(mission, controller.snapshot().progress);
  }

  public function build(controller:MissionController, tokens:ThemeTokens, ?showProgram:() -> Void):View {
    return new MissionPanelView(this, controller, tokens, showProgram);
  }

  /** Clears the failed robot's stop and runs its step again, keeping the finished steps. */
  function retryStep(controller:MissionController):Void {
    var simulation = controller.simulation;
    retryNotice = !simulation.retryFailedStep()
      ? "This step cannot be retried now: a retry is already under way, or more than one robot failed. "
      + "Restart the mission instead."
      : simulation.isRunning() ? "Retrying once the robot is ready…" : "Press Play to retry the step.";
    controller.requestRefresh();
  }

  /** Runs the whole session again from its initial state. */
  function restartMission(controller:MissionController):Void {
    var simulation = controller.simulation;
    retryNotice = null;
    if (simulation.reset()) simulation.start();
    controller.requestRefresh();
  }

  function recovery(controller:MissionController, retry:Bool, tokens:ThemeTokens):View {
    var actionStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      rowGap = 6.0,
      wrapMode = LayoutWrapMode.Wrap
    };
    var actions:Array<Keyed> = [];
    if (retry) {
      actions.push(new Keyed("retry",
        explained(new Button("Retry step", null, () -> retryStep(controller)),
        "Run the failed step again and keep the finished ones")));
    }
    actions.push(new Keyed("restart",
      explained(new Button("Restart mission", null, () -> restartMission(controller)),
      "Run everything again from the start")));
    var rows = [new Keyed("actions", new Row(actions, actionStyle))];
    var notice = retryNotice;
    if (notice != null) {
      rows.push(new Keyed("notice",
        new Text(notice, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
    return new Column(rows, style);
  }

  static function explained(anchor:View, text:String):View
    return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);

  static function paragraph(text:String, ?color:haxeon.ui.Color):Text
    return new Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function rounded(value:Float, unit:Float):String return '${Math.fround(value * unit) / unit}';

  /** A joint target in the units the machine controls use; a joint the open assembly does not have keeps its number. */
  static function jointTarget(controller:MissionController, joint:String, position:Float):String {
    var definition = controller.session.projectAssemblyDefinition;
    if (definition != null) {
      for (candidate in definition.joints) {
        if (candidate.id == joint) {
          return joint + ": "
            + switch (candidate.type) {
              case Prismatic: rounded(Metres.of(position).toMillimetres().value, 100) + " mm";
              case Revolute, Continuous: rounded(Radians.of(position).toDegrees().value, 100) + "°";
              default: rounded(position, 1000);
            };
        }
      }
    }
    return joint + ": " + rounded(position, 1000);
  }

  internal function describe(_context:BuildContext, controller:MissionController, tokens:ThemeTokens,
      showProgram:Null<() -> Void>):View {
    var state = controller.snapshot();
    var mission = state.mission;
    var style = fill();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = tokens.surface;
    var items = [new Keyed("heading", new Text("MISSION", null, tokens.textSecondary))];
    items.push(new Keyed("status", MissionStatusView.build(controller, tokens)));
    var stepFailed = state.progress != null && state.progress.phase == "failed";
    var machiningFailed = state.machining != null && CncSessionProvider.failure(controller.simulation) != null;
    if (stepFailed || machiningFailed) items.push(new Keyed("recovery", recovery(controller, stepFailed, tokens)));
    // A cell with several robot controllers runs one program on each; the panel follows one at a time.
    if (state.programs.length > 1) {
      items.push(new Keyed("programs", new Text("Robot program", null, tokens.textSecondary)));
      for (id in state.programs) {
        items.push(new Keyed("program-" + id,
          new Button(id, null, () -> controller.selectProgram(id), selected: id == state.selectedProgram)));
      }
    }
    if (state.machining != null) {
      items.push(new Keyed("machining-label", paragraph(state.machining.label)));
      items.push(new Keyed("machining-status",
        paragraph(state.machiningStatus, machiningFailed ? tokens.danger : tokens.textPrimary)));
      if (showProgram != null) {
        items.push(new Keyed("program",
          new Button("Open CNC program", null, showProgram)));
      }
      items.push(new Keyed("machining-task",
        paragraph("Run the CNC program to completion. Use the CNC panel for feed hold, resume and program details.",
        tokens.textSecondary)));
    }
    if (mission == null || mission.steps.length == 0) {
      if (!state.hasWork) {
        items.push(new Keyed("empty",
          paragraph("This project has no mission.", tokens.textSecondary)));
      }
      return new Column(items, style);
    }
    var active = controller.activeStep();
    // Before the mission starts there is no step to follow, only a picked one to let go of.
    if (!following && (active >= 0 || selected >= 0)) {
      items.push(new Keyed("follow",
        new Button(active >= 0 ? "Follow current step" : "Clear selection", null, () -> {
          following = true;
          followed = -1;
          selected = -1;
          scroll.jumpTo(scroll.offsetX, scroll.offsetY);
          lastOffset = scroll.offsetY;
          controller.requestRefresh();
        })));
    }
    var listStyle = fill();
    listStyle.clipVertical = true;
    var list = new ListView(model, listStyle, scroll, 300.0, selected, index -> {
      selected = index;
      // The details now stay on this step, so the way back to the running one has to be in sight.
      following = false;
      controller.inspectStep(index);
    }, itemMetadata: model, onScroll: _ -> {
      if (following) {
        following = false;
        controller.requestRefresh();
      }
    });
    items.push(new Keyed("steps", list));
    var detailIndex = selected >= 0 ? selected : active;
    if (detailIndex >= 0 && detailIndex < mission.steps.length) {
      var step = mission.steps[detailIndex];
      items.push(new Keyed("detail",
        paragraph((selected
        >= 0 ? "Selected" : "Current") + " step " + (detailIndex + 1) + " · " + MissionStepPresentation.label(step))));
      if (step.at != null) items.push(new Keyed("connector", paragraph("Connector: " + step.at.connector)));
      var pose = step.pose;
      if (pose != null) {
        items.push(new Keyed("pose",
          paragraph('Target: x ${rounded(pose.x, 1000)} m, y ${rounded(pose.y, 1000)} m · heading '
          + '${Math.round(pose.yaw * 180 / Math.PI)}°')));
      }
      if (step.joints != null) {
        items.push(new Keyed("joints",
          paragraph([for (joint in step.joints) jointTarget(controller, joint.joint, joint.position)].join("\n"))));
      }
      if (selected >= 0 && MissionStepPresentation.targetOf(step) == null) {
        items.push(new Keyed("no-target",
          paragraph("This step has no part of its own to show in the 3D view.", tokens.textSecondary)));
      }
    }
    return new Column(items, style);
  }

  static function fill():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }
}

/**
 * The mission's steps, each with how far it got. Observable, so the list, which keeps its rows while nothing they read
 * changed, follows the run. `MissionPanel.update` writes it between builds.
 */
private class MissionListModel implements ListViewModel implements ListViewItemMetadata implements Observable {
  var mission:Null<SceneArtifactMission> = null;
  /** The run's phase and place in the loop; an empty phase before it starts. */
  var phase = "";
  var stepIndex = -1;
  var completedInLoop = 0;

  public function new() {}

  public function show(mission:Null<SceneArtifactMission>,
      progress:Null<processkit.session.MissionPlayer.MissionProgress>):Void {
    var nextPhase = progress?.phase ?? "", nextStep = progress?.stepIndex ?? -1;
    var nextCompleted = progress?.completedInLoop ?? 0;
    if (this.mission != mission) this.mission = mission;
    if (phase != nextPhase) phase = nextPhase;
    if (stepIndex != nextStep) stepIndex = nextStep;
    if (completedInLoop != nextCompleted) completedInLoop = nextCompleted;
  }

  public function count():Int return mission?.steps?.length ?? 0;
  public function keyAt(index:Int):String return 'step-$index';
  public function estimatedExtent():Float return MissionPanel.ROW_HEIGHT;
  public function extentIsUniform():Bool return true;
  public function extentAt(index:Int):Float return MissionPanel.ROW_HEIGHT;
  public function extentRevisionAt(index:Int):Int return 0;
  public function totalExtent():Null<Float> return count() * MissionPanel.ROW_HEIGHT;

  /** How far step `index` got; empty while it has not started. */
  function stateOf(index:Int):String return index < completedInLoop ? "Done" : index != stepIndex ? ""
    : phase == "failed" ? "Failed" : phase == "executing" ? "Current" : "";

  function described(index:Int):String {
    var currentMission = mission;
    return currentMission == null ? "" : MissionStepPresentation.label(currentMission.steps[index]);
  }

  /**
   * Names the row by its number, which tells repeated steps apart. How far the step got is in the row's text: the list
   * asks for a kept row's name only once, so a name with it would go stale.
   */
  public function labelAt(index:Int):String return 'Step ${index + 1}: ' + described(index);

  public function enabledAt(index:Int):Bool return true;

  public function buildItem(index:Int):View {
    var state = stateOf(index);
    var text = '${index + 1}  ' + described(index) + (state == "" ? "" : " · " + state);
    return new MissionStepRow(text, state == "Done", state == "Current",
      state == "Failed");
  }
}

/** One numbered step of the mission. */
private struct MissionStepRow implements View {
  final label:String;
  final done:Bool;
  final current:Bool;
  final failed:Bool;

  public function new(label:String, done:Bool, current:Bool, failed:Bool) {
    this.label = label;
    this.done = done;
    this.current = current;
    this.failed = failed;
  }

  public function build(context:BuildContext):ViewRoot {
    var tokens = context.theme.tokens, style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.fixed(MissionPanel.ROW_HEIGHT);
    style.padding = new Insets(6.0, 6.0, 6.0, 6.0);
    if (current || failed) style.background = tokens.surfaceSunken;
    var color = failed ? tokens.danger : done ? tokens.textSecondary : tokens.textPrimary;
    // One row holds one line: a step longer than the dock is shortened in the middle, which keeps how far it got.
    return new Row([new Keyed("text", new MiddleEllipsisText(label, true, TextStyleOverride.foreground(color)))], style)
      .build(context);
  }
}

private struct MissionPanelView implements View {
  final panel:MissionPanel;
  final controller:MissionController;
  final tokens:ThemeTokens;
  final showProgram:Null<() -> Void>;
  public function new(panel:MissionPanel, controller:MissionController, tokens:ThemeTokens,
      showProgram:Null<() -> Void>) {
    this.panel = panel;
    this.controller = controller;
    this.tokens = tokens;
    this.showProgram = showProgram;
  }
  public function build(context:BuildContext):ViewRoot return panel.describe(context, controller, tokens,
    showProgram).build(context);
}

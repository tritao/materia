package materia.machine.sim.ui;

import app.core.ui.StudioPanel;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.Length;
import haxeon.ui.icons.IconName;
import std.Observable;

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
import materia.machine.sim.ui.MachineCapabilities.MissionStepLabelCapability;
import materia.process.session.MissionProcessSkill.MissionProcessSkillContributor;
import materia.process.session.MissionStepPresentation;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.spatial.Metres;
import materia.spatial.Radians;
import materia.toolpath.motion.CncSessionProvider;

/** Mission monitor, with recovery from a failed step. Other execution stays on the shared simulation transport. */
class MissionPanel implements Observable {
  /** Host extension slot key storing the per-host mission monitor panel. */
  public static final HOST_KEY = ExtensionKey<MissionPanel>("simulation.mission-panel", raw -> raw as? MissionPanel);

  /** Returns the per-host mission monitor panel, creating and registering it on first access. */
  public static function of(host:WorkbenchHost):MissionPanel {
    return host.extensions.getOrCreate(HOST_KEY, () -> {
      final contributors:Array<MissionProcessSkillContributor> = [];
      for (workbench in host.documentSession.workbenches().all()) {
        if (workbench.descriptor().id != "simulation") continue;
        for (capability in workbench.capabilities()) {
          final label = capability as? MissionStepLabelCapability;
          if (label != null) contributors.push(label.contributor);
        }
      }
      return MissionPanel(contributors);
    });
  }

  public static inline final ROW_HEIGHT = 32.0;
  final scroll = ScrollController();
  final stepLabels:Array<MissionProcessSkillContributor>;
  final model:MissionListModel;
  var source:Null<SceneArtifactMission>;
  var generation = -1;
  var selected = -1;
  var followed = -1;
  var lastOffset = 0.0;
  var following = true;
  /** What the last retry did, shown until the failure clears. */
  var retryNotice:Null<String> = null;

  public function new(?stepLabels:Array<MissionProcessSkillContributor>) {
    this.stepLabels = stepLabels ?? [];
    model = MissionListModel(this.stepLabels);
  }

  /** Run before retained dependencies are checked; building only describes the current presentation. */
  public function update(controller:MissionController):Void {
    final mission = controller.currentMission();
    final nextGeneration = controller.generation();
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
      final status = controller.status();
      if (status == null || status.progress.failure == null) retryNotice = null;
    }
    final active = controller.activeStep();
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
    return MissionPanelView(this, controller, tokens, showProgram);
  }

  /** Clears the failed robot's stop and runs its step again, keeping the finished steps. */
  function retryStep(controller:MissionController):Void {
    final simulation = controller.simulation;
    retryNotice = if (!simulation.retryFailedStep())
      "This step cannot be retried now: a retry is already under way, or more than one robot failed. "
      + "Restart the mission instead." else if (simulation.isRunning()) "Retrying once the robot is ready…"
      else "Press Play to retry the step.";
    controller.requestRefresh();
  }

  /** Runs the whole session again from its initial state. */
  function restartMission(controller:MissionController):Void {
    final simulation = controller.simulation;
    retryNotice = null;
    if (simulation.reset()) simulation.start();
    controller.requestRefresh();
  }

  function recovery(controller:MissionController, retry:Bool, tokens:ThemeTokens):View {
    final actionStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6.0,
      rowGap = 6.0,
      wrapMode = LayoutWrapMode.Wrap
    };
    final actions:Array<Keyed> = [];
    if (retry) {
      actions.push(Keyed("retry",
        explained(Button("Retry step", null, () -> retryStep(controller), leadingIcon: IconName.Play,
        iconSize: Length.px(13.0)),
        "Run the failed step again and keep the finished ones")));
    }
    actions.push(Keyed("restart",
      explained(Button("Restart mission", null, () -> restartMission(controller), leadingIcon: IconName.Reset,
      iconSize: Length.px(13.0)),
      "Run everything again from the start")));
    final rows = [Keyed("actions", Row(actions, actionStyle))];
    final notice = retryNotice;
    if (notice != null) {
      rows.push(Keyed("notice",
        Text(notice, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
    return Column(rows, style);
  }

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  static function paragraph(text:String, ?color:haxeon.ui.Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function rounded(value:Float, unit:Float):String return '${Math.fround(value * unit) / unit}';

  /** A joint target in the units the machine controls use; a joint the open assembly does not have keeps its number. */
  static function jointTarget(controller:MissionController, joint:String, position:Float):String {
    final definition = controller.session.projectAssemblyDefinition;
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
    final state = controller.snapshot();
    final mission = state.mission;
    final style = fill();
    style.padding = Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = tokens.surface;
    final items = [
      Keyed("heading", StudioPanel.sectionBar("MISSION", tokens, mission?.steps?.length))
    ];
    items.push(Keyed("status", MissionStatusView.build(controller, tokens)));
    final stepFailed = state.progress != null && state.progress.phase == "failed";
    final machiningFailed = state.machining != null && CncSessionProvider.failure(controller.simulation) != null;
    if (stepFailed || machiningFailed) items.push(Keyed("recovery", recovery(controller, stepFailed, tokens)));
    // A cell with several robot controllers runs one program on each; the panel follows one at a time.
    if (state.programs.length > 1) {
      items.push(Keyed("programs", Text("Robot program", null, tokens.textSecondary)));
      for (id in state.programs) {
        items.push(Keyed("program-" + id,
          Button(id, null, () -> controller.selectProgram(id), selected: id == state.selectedProgram)));
      }
    }
    if (state.machining != null) {
      items.push(Keyed("machining-label", paragraph(state.machining.label)));
      items.push(Keyed("machining-status",
        paragraph(state.machiningStatus, machiningFailed ? tokens.danger : tokens.textPrimary)));
      if (showProgram != null) {
        items.push(Keyed("program",
          Button("Open CNC program", null, showProgram, leadingIcon: IconName.Terminal, iconSize: Length.px(13.0))));
      }
      items.push(Keyed("machining-task",
        paragraph("Run the CNC program to completion. Use the CNC panel for feed hold, resume and program details.",
        tokens.textSecondary)));
    }
    if (mission == null || mission.steps.length == 0) {
      if (!state.hasWork) {
        items.push(Keyed("empty",
          paragraph("This project has no mission.", tokens.textSecondary)));
      }
      return Column(items, style);
    }
    final active = controller.activeStep();
    // Before the mission starts there is no step to follow, only a picked one to let go of.
    if (!following && (active >= 0 || selected >= 0)) {
      items.push(Keyed("follow",
        Button(active >= 0 ? "Follow current step" : "Clear selection", null, () -> {
          following = true;
          followed = -1;
          selected = -1;
          scroll.jumpTo(scroll.offsetX, scroll.offsetY);
          lastOffset = scroll.offsetY;
          controller.requestRefresh();
        }, leadingIcon: active >= 0 ? IconName.Play : IconName.Close, iconSize: Length.px(13.0))));
    }
    final listStyle = fill();
    listStyle.clipVertical = true;
    final list = ListView(model, listStyle, scroll, 300.0, selected, index -> {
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
    items.push(Keyed("steps", list));
    final detailIndex = selected >= 0 ? selected : active;
    if (detailIndex >= 0 && detailIndex < mission.steps.length) {
      final step = mission.steps[detailIndex];
      final detailRows:Array<Keyed> = [
        Keyed("detail",
          paragraph((selected
          >= 0 ? "Selected" : "Current") + " step " + (detailIndex + 1) + " · " + MissionStepPresentation.label(step,
          stepLabels)))
      ];
      if (step.at != null) detailRows.push(Keyed("connector", paragraph("Connector: " + step.at.connector)));
      final pose = step.pose;
      if (pose != null) {
        detailRows.push(Keyed("pose",
          paragraph('Target: x ${rounded(pose.x, 1000)} m, y ${rounded(pose.y, 1000)} m · heading '
          + '${Math.round(pose.yaw * 180 / Math.PI)}°', tokens.textSecondary)));
      }
      if (step.joints != null) {
        detailRows.push(Keyed("joints",
          paragraph([for (joint in step.joints) jointTarget(controller, joint.joint, joint.position)].join("\n"),
          tokens.textSecondary)));
      }
      if (selected >= 0 && MissionStepPresentation.targetOf(step) == null) {
        detailRows.push(Keyed("no-target",
          paragraph("This step has no part of its own to show in the 3D view.", tokens.textSecondary)));
      }
      items.push(Keyed("step-detail-card", StudioPanel.card(detailRows, tokens, Insets(10.0, 8.0, 10.0, 8.0), 4.0)));
    }
    return Column(items, style);
  }

  static function fill():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }
}

/**
 * The mission's steps, each with how far it got. Observable, so the list, which keeps its rows while nothing they read
 * changed, follows the run. `MissionPanel.update` writes it between builds.
 */
private class MissionListModel implements ListViewModel implements ListViewItemMetadata implements Observable {
  final stepLabels:Array<MissionProcessSkillContributor>;
  var mission:Null<SceneArtifactMission> = null;
  /** The run's phase and place in the loop; an empty phase before it starts. */
  var phase = "";
  var stepIndex = -1;
  var completedInLoop = 0;

  public function new(stepLabels:Array<MissionProcessSkillContributor>) this.stepLabels = stepLabels;

  public function show(mission:Null<SceneArtifactMission>,
      progress:Null<materia.process.session.MissionPlayer.MissionProgress>):Void {
    final nextPhase = progress?.phase ?? "";
    final nextStep = progress?.stepIndex ?? -1;
    final nextCompleted = progress?.completedInLoop ?? 0;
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
  public function totalExtent():Null<Float> return count() * MissionPanel.ROW_HEIGHT;

  /** How far step `index` got; empty while it has not started. */
  function stateOf(index:Int):String return if (index < completedInLoop) "Done" else if (index != stepIndex) ""
    else if (phase == "failed") "Failed" else if (phase == "executing") "Current" else "";

  function described(index:Int):String {
    final currentMission = mission;
    return currentMission == null
      ? "" : MissionStepPresentation.label(currentMission.steps[index], stepLabels);
  }

  /**
   * Names the row by its number, which tells repeated steps apart. How far the step got is in the row's text: the list
   * asks for a kept row's name only once, so a name with it would go stale.
   */
  public function labelAt(index:Int):String return 'Step ${index + 1}: ' + described(index);

  public function enabledAt(index:Int):Bool return true;

  public function buildItem(index:Int):View {
    final state = stateOf(index);
    final text = '${index + 1}  ' + described(index) + (state == "" ? "" : " · " + state);
    return MissionStepRow(text, state == "Done", state == "Current",
      state == "Failed");
  }
}

/** One numbered step of the mission. */
private struct MissionStepRow implements View {

  public function new(final label:String, final done:Bool, final current:Bool, final failed:Bool) {}

  public function build(context:BuildContext):ViewRoot {
    final tokens = context.theme.tokens;
    final style = LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.fixed(MissionPanel.ROW_HEIGHT);
    style.padding = Insets(6.0, 6.0, 6.0, 6.0);
    if (current || failed) style.background = tokens.surfaceSunken;
    final color = if (failed) tokens.danger else if (done) tokens.textSecondary else tokens.textPrimary;
    // One row holds one line: a step longer than the dock is shortened in the middle, which keeps how far it got.
    return Row([Keyed("text", MiddleEllipsisText(label, true, TextStyleOverride.foreground(color)))], style)
      .build(context);
  }
}

private struct MissionPanelView implements View {
  public function new(final panel:MissionPanel, final controller:MissionController, final tokens:ThemeTokens,
      final showProgram:Null<() -> Void>) {}
  public function build(context:BuildContext):ViewRoot return panel.describe(context, controller, tokens,
    showProgram).build(context);
}

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.PosedParts;
import materia.project.SceneArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningMission;

/**
  The drill-tap configuration as an editor scene with its Op 1 job (DRILL_TAP_PLAN.md DT9): the housing program cuts the
  bar between chuck and tailstock, indexing A with the program's A words.

  The scene shares the definitions of identical parts (`AssemblyPreview.scene`), so their collision hulls are stored
  once. The job's target is the in-process part (the housing with its tabs, Op 2's holes still solid) in the bar's
  own frame.
 **/
class DrillTapScene {
  public static inline final A_JOINT:String = DrillTapHousingProgram.A_JOINT;
  /** The job as the editor's mission: its status, progress and Play. */
  public static final MISSION:SceneArtifactMachiningMission = {
    id: "housing-op1",
    label: "Machine housing Op 1"
  };

  static function joining(c:materia.machine.component.MachineComponent):Bool
    return (c is materia.machine.standard.ScrewFastener) || (c is materia.machine.standard.HexNut)
      || (c is materia.machine.standard.FinePitchNut) || (c is materia.machine.standard.FlatWasher)
      || (c is materia.machine.standard.SocketSetScrew) || (c is materia.machine.standard.ParallelKey)
      || (c is materia.machine.standard.RetainingRing);

  public static function scene():std.bytes.Bytes {
    final l = DrillTapLayout();
    final assembly = DrillTapStudy.build(l);
    final data = AssemblyPreview.scene(assembly, "mill-drill-tap");
    // Fasteners, keys and rings are fixed in the parts they join: the simulation leaves them visual, which keeps the
    // machine inside the solver's collision capacity.
    AssemblyPreview.visualOnly(data, [for (row in assembly.components()) if (joining(row.component)) row.id]);
    final plan = DrillTapProcessPlan.plan(l);
    final tips:Array<DrillTapHousingProgram.HoleTip> = [];
    final op1 = DrillTapHousingProgram.build(l, plan.ops, "op1", plan.roughingCm3PerMin, tips);
    final op2Offset = DrillTapHousingProgram.workOffset(l, "op2");

    // The in-process part in the bar's frame: the part frame sits on the faceplate at A = 0.
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("drill-tap-scene"));
    state.forwardKinematics();
    final table:AssemblyFrame = state.worldPose("xyStage/table");
    final bar:AssemblyFrame = state.worldPose("workpiece");
    final part = F.compose(table,
      F.compose(F.translation(l.faceplateX, l.axisY, l.capacity.tableThickness), l.partFrame("op1", 0)));
    final target = PosedParts.moved(l.inProcessPart(), F.compose(F.inverse(bar), part));
    data.parts.push(AssemblyPreview.part("machining-target", "Housing after Op 1", target, "aluminium",
      {deflection: 0.01}));
    target.close();

    final tools = DrillTapHousingProgram.tools(l);
    final numbered = [for (tool in tools) tool];
    numbered.sort((a, b) -> std.Comparison.compare(a.number, b.number));
    final notes = data.recipeDiagnostics ?? [];
    notes.push('400 x 300 x 380 mm working travel with +${l.toolChangeHeight} mm for the tool change; gauge to table ${l.capacity.noseMin}-${l.capacity.noseMax} mm.');
    notes.push("Op 1 of the reference housing: the program from DrillTapHousingProgram, cut on the bar between chuck and tailstock.");
    final result:SceneArtifact.SceneArtifactData = {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: notes,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: data.project
    };
    MachiningArtifact.attach(result, {
      mission: MISSION,
      program: op1.source,
      axes: ["xyStage/x", "xyStage/y", "zAxis/z"],
      rotaryAxis: A_JOINT,
      spindle: "spindle/spindle",
      channelScope: "spindle",
      workOffset: [for (v in op1.workOffset) v / 1000],
      workOffsets: [{number: 55, offset: [for (v in op2Offset) v / 1000]}],
      tools: [for (tool in numbered) {number: tool.number, length: tool.length, profile: tool.profile().encode()}],
      stocks: ["workpiece"],
      toolPart: "spindle/tool",
      target: "machining-target",
      loop: false
    });
    return SceneArtifact.encode(result);
  }
}

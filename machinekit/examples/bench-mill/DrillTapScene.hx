import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;

/**
	The drill-tap configuration as an editor scene with its Op 1 job (DRILL_TAP_PLAN.md DT9): the housing program cuts the
	bar between chuck and tailstock, indexing A with the program's A words.

	The scene shares the definitions of identical parts (`AssemblyPreview.scene`), so their collision hulls are stored
	once. The job's target is the in-process part (the housing with its tabs, Op 2's holes still solid) in the bar's
	own frame.
**/
class DrillTapScene {
  public static inline var A_JOINT:String = DrillTapHousingProgram.A_JOINT;
  /** The job as the editor's mission: its status, progress and Play. */
  public static final MISSION:materia.project.SceneArtifact.SceneArtifactMachiningMission = {
    id: "housing-op1",
    label: "Machine housing Op 1"
  };

  static function joining(c:machinekit.component.MachineComponent):Bool
    return Std.isOfType(c, machinekit.standard.ScrewFastener) || Std.isOfType(c, machinekit.standard.HexNut)
      || Std.isOfType(c, machinekit.standard.FinePitchNut) || Std.isOfType(c, machinekit.standard.FlatWasher)
      || Std.isOfType(c, machinekit.standard.SocketSetScrew) || Std.isOfType(c, machinekit.standard.ParallelKey)
      || Std.isOfType(c, machinekit.standard.RetainingRing);

  public static function scene():std.bytes.Bytes {
    var l = new DrillTapLayout(), assembly = DrillTapStudy.build(l);
    var data = AssemblyPreview.scene(assembly, "mill-drill-tap");
    // Fasteners, keys and rings are fixed in the parts they join: the simulation leaves them visual, which keeps the
    // machine inside the solver's collision capacity.
    AssemblyPreview.visualOnly(data, [for (row in assembly.components()) if (joining(row.component)) row.id]);
    var plan = DrillTapProcessPlan.plan(l), tips:Array<DrillTapHousingProgram.HoleTip> = [];
    var op1 = DrillTapHousingProgram.build(l, plan.ops, "op1", plan.roughingCm3PerMin, tips);
    var op2Offset = DrillTapHousingProgram.workOffset(l, "op2");

    // The in-process part in the bar's frame: the part frame sits on the faceplate at A = 0.
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = new AssemblyState(model.definition("drill-tap-scene"));
    state.forwardKinematics();
    var table:AssemblyFrame = state.worldPose("xyStage/table"), bar:AssemblyFrame = state.worldPose("workpiece");
    var part = F.compose(table,
      F.compose(F.translation(l.faceplateX, l.axisY, l.capacity.tableThickness), l.partFrame("op1", 0)));
    var target = PosedParts.moved(l.inProcessPart(), F.compose(F.inverse(bar), part));
    data.parts.push(AssemblyPreview.part("machining-target", "Housing after Op 1", target, "aluminium", 0.01));
    target.close();

    var tools = DrillTapHousingProgram.tools(l);
    var numbered = [for (tool in tools) tool];
    numbered.sort((a, b) -> a.number - b.number);
    data.machining = {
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
    };
    var notes = data.recipeDiagnostics == null ? [] : data.recipeDiagnostics;
    notes.push('400 x 300 x 380 mm working travel with +${l.toolChangeHeight} mm for the tool change; gauge to table ${l.capacity.noseMin}-${l.capacity.noseMax} mm.');
    notes.push("Op 1 of the reference housing: the program from DrillTapHousingProgram, cut on the bar between chuck and tailstock.");
    data.recipeDiagnostics = notes;
    return SceneArtifact.encode(data);
  }
}

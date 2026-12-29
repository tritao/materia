import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.milling.MillPanel;
import materia.machine.milling.ZppWorkholding;
import materia.project.SceneArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningMission;
import materia.toolpath.setup.Fixture;
import materia.toolpath.tool.Tool;

/** Shared bearing-block setup, attached to a configuration's real table and spindle datums.
 * Motion limits are explicit kinematic preview assumptions, never motor ratings.
 */
class MillMachiningSetup {
  public static final MISSION:SceneArtifactMachiningMission = {
    id: "bearing-block",
    label: "Machine bearing block"
  };
  public final block = BearingBlock(BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT);
  final toolLength:Float;

  public function new(public final assembly:MachineAssembly, public final axes:Array<String>, table:String,
      tableTop:Float) {
    final poses = assembly.solvedPoses();
    final gauge = poses.get("spindle/spindle");
    final tip = poses.get("spindle/tool");
    if (gauge == null || tip == null) throw "Missing pose for spindle/spindle or spindle/tool";
    toolLength = gauge.z - tip.z;
    final model = materia.cad.modeling.AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("setup-datums");
    final z:materia.assembly.AssemblyDefinition.KinematicJoint =
      [for (j in definition.joints) if (j.id == axes[2]) j][0];
    final lower = z.limits.lower;
    if (lower == null) throw "Machining setup needs a bounded Z axis";
    final vise = ZppWorkholding(block.depth, block.width);
    final minimumBottom = gauge.z + lower - toolLength;
    if (tableTop + vise.seat.z < minimumBottom
      - 1e-6) {
      throw "Vise stock seat is below the tool's reachable Z range; select a qualified mounting adapter";
    }
    final tablePart:materia.machine.component.MachineComponent = [for (row in assembly.components()) if (row.id
      == table) row.component][0];
    if (tablePart.parameterNumber("width") < 204
      || tablePart.parameterNumber("depth") < 194) {
      throw "Table cannot support the 200 x 190 mm workholding adapter";
    }
    final origin = F.translation(gauge.x, gauge.y, tableTop);
    assembly.group("Workholding");
    assembly.include("workholding", vise, origin);
    final tablePose = poses.get(table);
    if (tablePose == null) throw 'Missing pose for $table';
    assembly.addMemberConnector(table, "viseMount", F.compose(F.inverse(tablePose), origin));
    assembly.addMemberConnector("workholding/body", "tableSeat", F.identity());
    assembly.addMate("vise-on-table", "fixed", table, "viseMount", "workholding/body", "tableSeat");
    final stockPose = F.translation(gauge.x, gauge.y, tableTop + vise.seat.z);
    assembly.addComponent("machining-stock",
      MillPanel(block.width, block.depth, block.height, "aluminium 6061"),
      stockPose);
    assembly.addMemberConnector("workholding/body", "blankSeat", F.compose(F.inverse(origin), stockPose));
    assembly.addMemberConnector("machining-stock", "seat", F.identity());
    assembly.addMate("blank-on-parallels", "fixed", "workholding/body", "blankSeat", "machining-stock", "seat");

  }

  public function scene(id:String, notes:Array<String>):std.bytes.Bytes {
    final data:materia.project.SceneArtifact.SceneArtifactData = SceneArtifact.decode(MillProject.scene(assembly,
      id,
      notes));
    final baseDefinition = data.assemblyDefinition;
    if (baseDefinition == null) throw "Machining setup needs an assembly definition";
    // No drive ratings are synthesized for this packaging model. Bound preview motion explicitly.
    final boundedJoints = [for (joint in baseDefinition.joints) if (axes.contains(joint.id))({
      id: joint.id,
      type: joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: {
        lower: joint.limits.lower,
        upper: joint.limits.upper,
        velocity: 20,
        effort: joint.limits.effort,
        overtravel: joint.limits.overtravel,
        acceleration: 100,
        jerk: {
          maximum: 1000,
          source: "Mill machining packaging preview: explicit 1000 mm/s^3 commissioning assumption (0.1 s acceleration rise to the authored 100 mm/s^2); no fitted-drive rating or measured structural guarantee"
        },
        rackingTolerance: joint.limits.rackingTolerance,
        assumptions: joint.limits.assumptions,
        detents: joint.limits.detents,
        rest: joint.limits.rest
      },
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      driven: joint.driven,
      includePath: joint.includePath,
      passive: joint.passive,
      stop: joint.stop,
      biasForce: joint.biasForce
    }:materia.assembly.AssemblyDefinition.KinematicJoint) else joint];
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: baseDefinition.schemaVersion,
      id: baseDefinition.id,
      lengthUnit: baseDefinition.lengthUnit,
      definitions: baseDefinition.definitions,
      occurrences: baseDefinition.occurrences,
      joints: boundedJoints,
      couplings: baseDefinition.couplings,
      assemblies: baseDefinition.assemblies,
      exposedConnectors: baseDefinition.exposedConnectors,
      mates: baseDefinition.mates,
      actuators: baseDefinition.actuators,
      encoders: baseDefinition.encoders,
      elasticNetworks: baseDefinition.elasticNetworks,
      sensors: baseDefinition.sensors,
      switches: baseDefinition.switches
    };
    final state = AssemblyState(definition);
    final gauge = state.worldPose("spindle/spindle");
    final stock = state.worldPose("machining-stock");
    final offset = [
      stock.x - block.width / 2 - gauge.x,
      stock.y - block.depth / 2 - gauge.y,
      stock.z + block.height - gauge.z
    ];
    final fixtures:Array<Fixture> = [];
    final inverse = F.inverse(F.translation(stock.x - block.width / 2,
      stock.y - block.depth / 2, stock.z + block.height));
    for (row in assembly.components()) {
      if (row.id.startsWith("workholding/")) {
        final rowId = row.id;
        final component = row.component;
        final geometry = component.geometry();
        final bounds = geometry.shape.bounds();
        final lo = bounds.get_min();
        final hi = bounds.get_max();
        final pose = F.compose(inverse, state.worldPose(rowId));
        final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        final high = [
          Math.NEGATIVE_INFINITY,
          Math.NEGATIVE_INFINITY,
          Math.NEGATIVE_INFINITY
        ];
        for (x in [lo.get_x(), hi.get_x()]) {
          for (y in [lo.get_y(), hi.get_y()]) {
            for (z in [lo.get_z(), hi.get_z()]) {
              final p = F.transformPoint(pose, x, y, z);
              final v = [p.x, p.y, p.z];
              for (i in 0...3) {
                low[i] = Math.min(low[i], v[i]);
                high[i] = Math.max(high[i], v[i]);
              }
            }
          }
        }
        geometry.close();
        fixtures.push(Fixture(rowId,
          low[0] / 1000,
          high[0] / 1000,
          low[1] / 1000,
          high[1] / 1000,
          low[2] / 1000,
          high[2] / 1000));
      }
    }
    final reference = BenchMill(false, false);
    final holder:materia.machine.component.MachineComponent = [for (row in assembly.components()) if (row.id
      == "spindle/holder") row.component][0];
    final holderGeometry = holder.geometry();
    final holderBounds = holderGeometry.shape.bounds();
    final holderDiameter = 2 * Math.max(Math.abs(holderBounds.get_min().get_x()),
      Math.abs(holderBounds.get_max().get_x()));
    holderGeometry.close();
    final tool = Tool.shaped(1,
      toolLength / 1000,
      reference.tool.cutter().withHolder(holderDiameter / 1000, (toolLength - reference.tool.stickout) / 1000));
    final target = block.geometry();
    final program = BearingBlockJob.generate({tools: [tool], fixtures: fixtures, workOffset: offset, start: [0, 0, 0]},
      block,
      target);
    data.parts.push(AssemblyPreview.part("machining-target",
      "Finished bearing block", target, block.materialId, {deflection: 0.002}));
    target.close();
    final diagnostics = data.recipeDiagnostics?.copy() ?? [];
    diagnostics.push("Workholding uses ZPP AR155-I pneumatic-vise, manual TS96-155 plate and TS96 pull-stud STEP geometry. The hard-jaw setup is preset for a 60 mm blank. Air ports are exposed; jaw-release travel is a 2 mm-per-jaw packaging assumption. Valve, pressure, force and pressure-loss behavior are not simulated.");
    diagnostics.push("Bearing-block mission uses kinematic preview limits: 20 mm/s and 100 mm/s². Drive performance and cutting loads are not qualified.");
    final result:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: definition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: diagnostics,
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
      setupJoints: [{joint: "workholding/half-opening", position: block.width / 2000, tolerance: 0.00005}],
      kinematicPreview: true,
      mission: MISSION,
      program: program,
      axes: axes,
      spindle: "spindle/spindle",
      channelScope: "spindle",
      workOffset: [for (v in offset) v / 1000],
      tools: [{number: 1, length: tool.length, profile: tool.profile().encode()}],
      stocks: ["machining-stock"],
      toolPart: "spindle/tool",
      loadedTool: 1,
      target: "machining-target",
      loop: false
    });
    return SceneArtifact.encode(result);
  }
}

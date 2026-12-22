package robotkit.policy;

import robotkit.policy.PolicySpec.CommandSpec;
import robotkit.policy.PolicySpec.HoldSpec;
import robotkit.policy.PolicySpec.ImuSpec;
import robotkit.policy.PolicySpec.ObservationTerm;
import robotkit.policy.PolicySpec.RecurrentState;
import robotkit.policy.PolicySpecHxdSchema.HxdPolicy;
import robotkit.policy.PolicySpecHxdSchema.HxdPolicyObservation;
import std.document.Block;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Value;
import std.fs.Files;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.Hxd;
import std.schema.Schema;

/** Bound HXD policy document compiled to a validated PolicySpec with lossless editing support. */
class PolicySpecHxd {
  public final binding:Binding<HxdPolicy>;
  public final spec:PolicySpec;
  final schema:Schema;
  final context:Context;

  function new(binding:Binding<HxdPolicy>, spec:PolicySpec, schema:Schema, context:Context) {
    this.binding = binding;
    this.spec = spec;
    this.schema = schema;
    this.context = context;
  }

  public var source(get, never):String;

  function get_source():String return binding.document.source;

  public var policy(get, never):HxdPolicy;

  function get_policy():HxdPolicy return binding.value;

  /** Parse an HXD policy source string and compile it to a validated PolicySpec. */
  public static function parse(source:String, ?schema:Schema, ?context:Context):Result<PolicySpecHxd, String> {
    final resolvedSchema = schema == null ? try PolicySpecHxdSchema.load() : schema;
    final resolvedContext = context ?? PolicyHxdUnits.siContext();
    final bound = try Hxd.bind<HxdPolicy>(source, resolvedSchema, resolvedContext, PolicySpecHxdSchema.blockPath);
    return build(bound, resolvedSchema, resolvedContext);
  }

  /** Load an HXD policy file from disk and compile it to a validated PolicySpec. */
  public static function loadFile(path:String, ?schema:Schema, ?context:Context):Result<PolicySpecHxd, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return parse(source, schema, context);
  }

  static function build(binding:Binding<HxdPolicy>, schema:Schema, context:Context):Result<PolicySpecHxd, String> {
    final compiled = try compile(binding.value);
    return Ok(new PolicySpecHxd(binding, compiled, schema, context));
  }

  /** Look up an authored HXD block by its `#id`. */
  public function blockById(id:String):Null<Block> return binding.document.byId(id);

  /** Apply lossless literal field edits via `Binding.edit` and recompile the PolicySpec. */
  public function edit(changes:Array<{field:Field, value:Value}>):Result<PolicySpecHxd, String> {
    final nextBinding = try binding.edit(changes);
    return build(nextBinding, schema, context);
  }

  /** Losslessly edit a single literal field by block `#id` and field name. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<PolicySpecHxd, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final field = block.field(fieldName);
    if (field == null) return Err('Missing field $fieldName on block #$blockId');
    return edit([{field: field, value: value}]);
  }

  /** Losslessly insert or replace a field expression via `Document.setField` and rebind. */
  public function setField(blockId:String,
      fieldName:String,
      expressionText:String,
      ?replace:String):Result<PolicySpecHxd, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final nextDoc = switch binding.document.setField(block, fieldName, expressionText, replace) {
      case Ok(doc): doc;
      case Err(problem): return Err(problem.describe(binding.document.source));
    };
    final nextBinding = try Hxd.bind<HxdPolicy>(nextDoc.source, schema, context, PolicySpecHxdSchema.blockPath);
    return build(nextBinding, schema, context);
  }

  /** Apply structural edits (`Rename`, `Move`, `Insert`, `Delete`) and recompile the PolicySpec. */
  public function restructure(changes:Array<StructureEdit>):Result<PolicySpecHxd, String> {
    final nextBinding = try binding.restructure(changes);
    return build(nextBinding, schema, context);
  }

  /** Rename a block's primary label losslessly and rewrite all references to its 2-segment path. */
  public function renameBlock(blockId:String, newLabel:String):Result<PolicySpecHxd, String> {
    final block = binding.document.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    return restructure([StructureEdit.Rename(block, 0, newLabel)]);
  }

  static function compile(data:HxdPolicy):Result<PolicySpec, String> {
    if (data.version != PolicySpec.VERSION)
      return Err('policy spec version ${data.version} is not supported (expected ${PolicySpec.VERSION})');

    final name = labelOf(data.header);
    final controlPeriod = switch resolveControlPeriod(data) {
      case Ok(period): period;
      case Err(error): return Err('policy spec "$name": $error');
    };

    if (data.io.length != 1) return Err('policy spec "$name": expected exactly one io block, got ${data.io.length}');
    if (data.imu.length != 1) return Err('policy spec "$name": expected exactly one imu block, got ${data.imu.length}');
    if (data.command.length != 1)
      return Err('policy spec "$name": expected exactly one command block, got ${data.command.length}');
    if (data.hold.length > 1)
      return Err('policy spec "$name": expected at most one hold block, got ${data.hold.length}');

    final provenance = new Map<String, String>();
    for (entry in data.provenance) provenance.set(labelOf(entry.header), entry.value);

    final joints:Array<String> = [];
    final defaultPose:Array<Float> = [];
    final kp:Array<Float> = [];
    final kd:Array<Float> = [];
    for (joint in data.joint) {
      final jointId = joint.id ?? labelOf(joint.header);
      if (jointId.trim().length == 0) return Err('policy spec "$name": joint ID must not be empty');
      joints.push(jointId);
      defaultPose.push(joint.default_pose.amount);
      kp.push(joint.kp.amount);
      kd.push(joint.kd.amount);
    }

    final observations:Array<ObservationTerm> = [];
    for (obs in data.observation) {
      switch compileObservation(obs) {
        case Ok(term): observations.push(term);
        case Err(error): return Err('policy spec "$name": $error');
      }
    }

    final io = data.io[0];
    final recurrent:Array<RecurrentState> = [for (state in data.recurrent) {input: state.input, output: state.output}];

    final imuData = data.imu[0];
    if (imuData.rotation.length != 4)
      return Err('policy spec "$name": imu rotation quaternion requires 4 values, got ${imuData.rotation.length}');
    final imu:ImuSpec = {
      id: labelOf(imuData.header),
      link: imuData.link,
      position: [imuData.x.amount, imuData.y.amount, imuData.z.amount],
      rotation: imuData.rotation.copy()
    };

    var hold:Null<HoldSpec> = null;
    if (data.hold.length == 1) {
      final holdData = data.hold[0];
      if (!Math.isFinite(holdData.kp.amount) || holdData.kp.amount < 0.0 || !Math.isFinite(holdData.kd.amount)
        || holdData.kd.amount < 0.0) return Err('policy spec "$name": hold gains must be finite and non-negative');
      final pose = new Map<String, Float>();
      for (entry in holdData.hold_pose) {
        final jointId = entry.id ?? labelOf(entry.header);
        if (!Math.isFinite(entry.angle.amount))
          return Err('policy spec "$name": hold pose "$jointId" must be finite');
        pose.set(jointId, entry.angle.amount);
      }
      hold = {kp: holdData.kp.amount, kd: holdData.kd.amount, pose: pose};
    }

    final cmd = data.command[0];
    final command:CommandSpec = {
      limit: [cmd.max_vx.amount, cmd.max_vy.amount, cmd.max_wz.amount],
      acceleration: [cmd.accel_vx.amount, cmd.accel_vy.amount, cmd.accel_wz.amount]
    };

    try {
      return Ok(new PolicySpec({
        name: name,
        source: provenance,
        model: data.model,
        controlPeriod: controlPeriod,
        historyLength: data.history_length,
        joints: joints,
        defaultPose: defaultPose,
        kp: kp,
        kd: kd,
        actionScale: data.action_scale,
        observation: observations,
        observationInput: io.observation,
        actionOutput: io.action,
        recurrent: recurrent,
        imu: imu,
        hold: hold,
        command: command
      }));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function resolveControlPeriod(data:HxdPolicy):Result<Float, String> {
    final period = data.control_period;
    final rate = data.control_rate;
    if (period == null && rate == null) return Err("requires control_period or control_rate");
    if (period != null && rate != null) {
      if (!(rate.amount > 0.0) || !Math.isFinite(rate.amount)) return Err("control_rate must be positive");
      final fromRate = 1.0 / rate.amount;
      if (Math.abs(period.amount - fromRate) > 1e-9)
        return Err('control_period (${period.amount}s) conflicts with control_rate (${rate.amount}Hz)');
      return Ok(period.amount);
    }
    if (period != null) return Ok(period.amount);
    if (rate == null || !(rate.amount > 0.0) || !Math.isFinite(rate.amount))
      return Err("control_rate must be positive");
    return Ok(1.0 / rate.amount);
  }

  static function compileObservation(obs:HxdPolicyObservation):Result<ObservationTerm, String> {
    final kind = obs.term ?? labelOf(obs.header);
    final rawScale = obs.scale;
    final scale = rawScale == null ? [1.0] : rawScale.copy();
    return switch kind {
      case "angularVelocity", "angular_velocity":
        Ok(AngularVelocity(scale));
      case "projectedGravity", "projected_gravity":
        Ok(ProjectedGravity(scale));
      case "velocityCommand", "velocity_command":
        Ok(VelocityCommand(scale));
      case "jointPosition", "joint_position":
        Ok(JointPosition(scale));
      case "jointVelocity", "joint_velocity":
        Ok(JointVelocity(scale));
      case "lastAction", "last_action":
        Ok(LastAction(scale));
      case "gaitPhase", "gait_phase":
        final period = obs.period;
        if (period == null) return Err('observation "$kind" requires a period quantity');
        Ok(GaitPhase(period.amount));
      case _:
        Err('unknown observation term "$kind"');
    };
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}

package materia.robot.serial;

import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.StopMode;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.runtime.RuntimeRobotAdapter;

import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;

/** Physical serial board target, controller identity, wiring layout, and error budget. */
typedef SerialRobotDevice = {
  devicePath:String,
  controllerHex:String,
  layout:DeviceLayout,
  maxTargetError:Float
}

/** Optional serial link, runtime timing, process channel, and step-tick settings for SerialRobot. */
typedef SerialRobotOptions = {
  ?baud:Int,
  ?ownerPeriodNs:Int64,
  ?processingAllowanceNs:Int64,
  ?channels:Array<ProcessChannelDeclaration>,
  ?stepTickHz:Int,
  ?linkLossTimeoutNs:Int64,
  ?clockSyncBoundNs:Int64
}

/**
 * RobotWorld adapter that owns and starts a serial runtime for one board, wired to the model's
 * actuators by a device layout.
 */
class SerialRobot implements Robot implements std.Disposable {
  final adapter:RuntimeRobotAdapter;

  public function new(id:RobotId,
      model:RobotModel,
      profile:materia.robot.profile.RobotProfile,
      device:SerialRobotDevice,
      ?options:SerialRobotOptions) {
    final devicePath = device.devicePath;
    final controllerHex = device.controllerHex;
    final layout = device.layout;
    final maxTargetError = device.maxTargetError;
    final baud = options?.baud ?? 115200;
    final ownerPeriodNs = options?.ownerPeriodNs;
    final processingAllowanceNs = options?.processingAllowanceNs;
    final channels = options?.channels;
    final stepTickHz = options?.stepTickHz ?? 40000;
    final linkLossTimeoutNs = options?.linkLossTimeoutNs;
    final clockSyncBoundNs = options?.clockSyncBoundNs;
    if (id == null || id == "") throw "SerialRobot requires a non-empty logical ID";
    if (model == null) throw "SerialRobot requires a robot model";
    if (layout == null) throw "SerialRobot requires a device layout";
    final binding = DeviceBinding.bind(model, layout, stepTickHz);
    // The runtime plans on the binding's model, whose actuator rates are what the step tick can drive.
    final blueprint:RobotRuntimeBlueprint = RobotRuntimeCompiler.compile(binding.model, profile);
    if (channels != null) {
      for (channel in channels) blueprint.channels.push(channel);
    }
    if (ownerPeriodNs != null) blueprint.ownerPeriodNs = ownerPeriodNs;
    if (processingAllowanceNs != null) blueprint.serialProcessingAllowanceNs = processingAllowanceNs;
    final runtime = materia.robot.serial.SerialRuntimeEndpoint.createRuntime(blueprint,
      devicePath,
      controllerHex,
      binding,
      maxTargetError,
      {
        baud: baud,
        linkLossTimeoutNs: linkLossTimeoutNs,
        clockSyncBoundNs: clockSyncBoundNs
      });
    adapter = RuntimeRobotAdapter(id,
      runtime,
      model.name,
      [for (link in model.links) link.id],
      [for (joint in model.joints) joint.id],
      {
        ownsRuntime: true,
        startRuntime: true,
        faultMessage: "serial endpoint fault"
      });
  }

  public function id():RobotId return adapter.id();
  public function status():RobotStatus return adapter.status();
  public function description():RobotDescription return adapter.description();
  public function capabilities():RobotCapabilities return adapter.capabilities();
  public function snapshot():RobotSnapshot return adapter.snapshot();
  public function streams():materia.robot.streams.SensorStreams return adapter.streams();
  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return adapter.events(afterOrdinal, max);
  public function fault():Null<RobotFault> return adapter.fault();
  public function submit(command:RobotCommand):Void adapter.submit(command);
  public function stop(mode:StopMode):Void adapter.stop(mode);
  public function resetSafety():Void adapter.resetSafety();
  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void adapter.setChangeListener(listener);
  public function close():Void adapter.close();

  public function dispose():Void {
    close();
  }
}

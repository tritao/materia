package materia.machine.contracts;

/** Cylinder flow law; setup owns the phase profile of a hydraulic binding. */
enum CylinderControlSpec {
  PressureEffort(ratedSpeedMmPerSecond:Float);
  FlowLimited;
}

/** Directional spool behaviour exposed by a fluid valve component. */
enum ValveControlSpec {
  PressureEffort(doubleSolenoid:Bool, normallyToA:Bool);
  /** Directional valve with cross-piloted 3:1 non-return checks on both cylinder ports. */
  PressureHeld(doubleSolenoid:Bool, normallyToA:Bool);
  ClosedCentre;
}

/** Typed mechanical and force data shared by fluid-powered cylinder components. */
interface CylinderSpec {
  function boreMm():Float;
  function rodMm():Float;
  function strokeMm():Float;
  function controlSpec():CylinderControlSpec;
  function extendForce(pressurePa:Float):Float;
  function retractForce(pressurePa:Float):Float;
}

/** Typed spool behavior exposed by a directional valve component. */
interface ValveSpec {
  function controlSpec():ValveControlSpec;
}

/** A part that states gauge pressure in Pa at a fluid supply port. */
interface PressureSource {
  function outputPressure(port:String):Float;
  function regulatedFrom(port:String):Null<String>;
}

/** A cylinder held at regulated pressure to carry part of an axis's weight. */
interface CounterbalanceSpec {
  function liftAreaMm2():Float;
  function airPort():String;
  function liftConnector():String;
}

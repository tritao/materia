package app.project;

import app.simulation.ApplicationSimulation;
import app.simulation.SensorConfiguration;
import projectkit.scene.SceneObjectData;
/** Data-only output populated by a compiled setup script. */
class ScriptedSetup implements std.Disposable {
  public private(set) var reference:String = "";
  public private(set) var version:Int = 0;
  public private(set) var sensors:Null<SensorConfiguration> = null;
  public private(set) var objects:Array<SceneObjectData> = [];
  public private(set) var backend:Int = ApplicationSimulation.MUJOCO;
  public private(set) var timestep:Float = 0.01;
  public function new() {}
  public function define(reference:String,
      version:Int,
      sensors:SensorConfiguration,
      objects:Array<SceneObjectData>,
      backend:Int,
      timestep:Float):Void {
    if (this.sensors != null) throw "Setup script output was defined more than once";
    this.reference = reference;
    this.version = version;
    this.sensors = sensors;
    this.objects = objects;
    this.backend = backend;
    this.timestep = timestep;
  }
  public function dispose():Void {
    sensors?.dispose();
    sensors = null;
  }
}

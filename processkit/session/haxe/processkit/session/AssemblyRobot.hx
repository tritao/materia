package processkit.session;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactPlace;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.model.RobotModel;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulatedRobot;

/**
 * A simulated part: it rides link `linkIndex` of robot `robotIndex` at `offset` (metres, in the
 * link's frame; several parts of one rigid body share a link), and its scene geometry is centred at
 * `center` in its own frame.
 */
typedef AssemblyPart = {
  id:String,
  robotIndex:Int,
  linkIndex:Int,
  offset:materia.assembly.AssemblyRecord.AssemblyFrame,
  center:Array<Float>
};

/**
 * The project's assembly as one simulated robot: a link per rigid body, with
 * its parts' mass, collision hulls and closures taken from the project's
 * physical data and the scene's part objects.
 */
class AssemblyRobot {
  public static function missionFrameName(at:SceneArtifactPlace):String return "mission:"
    + at.occurrence + "/" + at.connector;
  public final robot:SimulatedRobot;
  public final runtime:RobotRuntime;
  public final model:RobotModel;
  /** The runtime blueprint the robot was compiled to, for motion planners that need its limits. */
  public final blueprint:RobotRuntimeBlueprint;
  public final parts:Array<AssemblyPart>;
  /** The collision hull of each part that has one, in the frame of the link that carries it (metres), by occurrence id. */
  public final shapes:Array<RobotRuntimeLinkShape>;
  /** Parts whose collision shape could not be made exact, each tagged with its part. */
  public final warnings:Array<String>;
  /**
   * The drive of a wheeled assembly, which takes body twists; its wheels roll the chassis over the
   * floor in the simulation. Null for an assembly fixed to the world.
   */
  public final mobile:Null<MobileBase>;
  /** The robot's root link, its chassis when it drives: the body frame of its localization. */
  public final rootLink:String;
  /** The frame of each tool's contact on the robot's model, by the contact's occurrence. */
  public final toolFrames:Map<String, robotkit.model.Frame>;
  /** CAD sensor frames, including image and laser sensors hosted above the joint runtime. */
  public final sensorFrames:Map<String, robotkit.model.Frame>;
  /** Connector frames used as endpoints of planned mission chains. */
  public final missionFrames:Map<String, robotkit.model.Frame>;
  /** The heaters of a printer's virtual device, or null when the assembly has none. */
  public final heaters:Null<robotkit.simulation.VirtualHeaters>;

  public function new(robot:SimulatedRobot,
      runtime:RobotRuntime,
      model:RobotModel,
      blueprint:RobotRuntimeBlueprint,
      parts:Array<AssemblyPart>,
      shapes:Array<RobotRuntimeLinkShape>,
      warnings:Array<String>,
      mobile:Null<MobileBase>,
      toolFrames:Map<String, robotkit.model.Frame>,
      missionFrames:Map<String, robotkit.model.Frame>,
      heaters:Null<robotkit.simulation.VirtualHeaters>,
      ?sensorFrames:Map<String, robotkit.model.Frame>) {
    this.heaters = heaters;
    this.robot = robot;
    this.runtime = runtime;
    this.model = model;
    this.blueprint = blueprint;
    this.parts = parts;
    this.shapes = shapes;
    this.warnings = warnings;
    this.mobile = mobile;
    this.toolFrames = toolFrames;
    this.sensorFrames = sensorFrames == null ? new Map<String, robotkit.model.Frame>():sensorFrames;
    this.missionFrames = missionFrames;
    var children = [for (joint in model.joints) joint.child];
    var roots = [for (link in model.links) if (children.indexOf(link) < 0) link];
    if (roots.length != 1) throw "The assembly robot needs exactly one root link";
    rootLink = roots[0].id;
  }

  /** The simulated part with scene id `id` (`project:<occurrence>`). */
  public function part(id:String):AssemblyPart {
    for (entry in parts) if (entry.id == id) return entry;
    throw 'Part "$id" is not part of the simulated assembly';
  }

  /** The world pose of a part's own frame, from its link's pose and its offset on that link. */
  public static function partPose(simulation:Simulation, part:AssemblyPart):{
    position:Array<Float>,
    rotation:Array<Float>
  } return compose(simulation.linkPose(part.robotIndex, part.linkIndex),
    part.offset);

  /** `pose` followed by `offset`: positions in metres, rotations as xyzw quaternions. */
  public static function compose(pose:{position:Array<Float>, rotation:Array<Float>},
      offset:materia.assembly.AssemblyRecord.AssemblyFrame):{
        position:Array<Float>,
        rotation:Array<Float>
      } return composeComponents(pose.position,
    pose.rotation,
    offset);

  /** Compose directly from pose components without allocating a temporary pose wrapper. */
  public static function composeComponents(position:Array<Float>,
      rotation:Array<Float>,
      offset:materia.assembly.AssemblyRecord.AssemblyFrame):{
        position:Array<Float>,
        rotation:Array<Float>
      } {
    var q = rotation;
    var x = q[0], y = q[1], z = q[2], w = q[3];
    var tx = 2 * (y * offset.z - z * offset.y);
    var ty = 2 * (z * offset.x - x * offset.z);
    var tz = 2 * (x * offset.y - y * offset.x);
    return {
      position: [
        position[0] + (offset.x + w * tx + y * tz - z * ty),
        position[1] + (offset.y + w * ty + z * tx - x * tz),
        position[2] + (offset.z + w * tz + x * ty - y * tx)
      ],
      rotation: [
        w * offset.qx + x * offset.qw + y * offset.qz - z * offset.qy,
        w * offset.qy - x * offset.qz + y * offset.qw + z * offset.qx,
        w * offset.qz + x * offset.qy - y * offset.qx + z * offset.qw,
        w * offset.qw - x * offset.qx - y * offset.qy - z * offset.qz
      ]
    };
  }

  /** Compose a link pose and part offset into reusable frame storage. */
  public static function composeComponentsInto(position:Array<Float>,
      rotation:Array<Float>,
      offset:materia.assembly.AssemblyRecord.AssemblyFrame,
      target:AssemblyFrame):Void {
    var x = rotation[0], y = rotation[1], z = rotation[2], w = rotation[3];
    var tx = 2 * (y * offset.z - z * offset.y);
    var ty = 2 * (z * offset.x - x * offset.z);
    var tz = 2 * (x * offset.y - y * offset.x);
    target.x = position[0] + offset.x + w * tx + y * tz - z * ty;
    target.y = position[1] + offset.y + w * ty + z * tx - x * tz;
    target.z = position[2] + offset.z + w * tz + x * ty - y * tx;
    target.qx = w * offset.qx + x * offset.qw + y * offset.qz - z * offset.qy;
    target.qy = w * offset.qy - x * offset.qz + y * offset.qw + z * offset.qx;
    target.qz = w * offset.qz + x * offset.qy - y * offset.qx + z * offset.qw;
    target.qw = w * offset.qw - x * offset.qx - y * offset.qy - z * offset.qz;
  }

  /** `v` turned by the xyzw quaternion `q`. */
  public static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    var x = q[0], y = q[1], z = q[2], w = q[3];
    var tx = 2 * (y * v[2] - z * v[1]), ty = 2 * (z * v[0] - x * v[2]), tz = 2 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx];
  }

  /**
   * The frame of the connector `at` names, in its occurrence's own frame and the assembly's CAD
   * units, whichever occurrence of a shared definition it is.
   */
  public static function connectorFrame(assembly:AssemblyDefinition, at:SceneArtifactPlace):AssemblyFrame {
    var flat = AssemblyDefinitionFlattener.flatten(assembly);
    var definitionId:Null<String> = null;
    for (item in flat.occurrences) if (item.id == at.occurrence) definitionId = item.definition;
    if (definitionId == null) throw 'The assembly has no occurrence "${at.occurrence}"';
    for (component in flat.definitions) if (component.id
      == definitionId) for (connector in component.connectors) if (connector.name
      == at.connector) return connector.frame;
    throw 'Occurrence "${at.occurrence}" has no connector "${at.connector}"';
  }

  /** The id the assembly's robot takes in the world. */
  public static function idFor(assembly:AssemblyDefinition,
      ?controllerId:String):String return "assembly:" + assembly.id + (controllerId == null ? "" : ":" + controllerId);
}

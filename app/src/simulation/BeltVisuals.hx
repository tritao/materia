package app.simulation;

import NativeKitScene;
import app.project.ProjectDocumentSession;
import processkit.session.AssemblyRobot;

import machinekit.transmission.TimingBelt;
import machinekit.transmission.TimingBelt.BeltWrap;
import machinekit.transmission.TimingBeltParts;
import machinekit.transmission.TimingBeltParts.BeltPartMesh;
import machinekit.transmission.TimingBeltParts.BeltPlacement;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactBeltVisual;
import nativekit.scene.GeometryData;
import nativekit.scene.Transform;
import processkit.session.AssemblyRobot.AssemblyPart;
import robotkit.simulation.SimulationPresentationSnapshot;

private typedef BeltAttachment = {
  var part:AssemblyPart;
  var x:Float;
  var y:Float;
  var z:Float;
}

private class BeltDisplay {
  public final visual:SceneArtifactBeltVisual;
  public final part:AssemblyPart;
  public final attachments:Array<BeltAttachment>;
  public final driver:Int;
  /** The belt's parts on its current route; null until it is first shown. */
  public var parts:Null<TimingBeltParts> = null;
  public var route:Array<BeltWrap> = [];
  public var phase:Float = Math.NaN;
  /** Attachment centres in the belt frame at the last presentation, by wrap. */
  public final currentX:Array<Float>;
  public final currentY:Array<Float>;
  public function new(visual:SceneArtifactBeltVisual,
      part:AssemblyPart, attachments:Array<BeltAttachment>, driver:Int) {
    this.visual = visual;
    this.part = part;
    this.attachments = attachments;
    this.driver = driver;
    currentX = [for (_ in attachments) 0.0];
    currentY = [for (_ in attachments) 0.0];
  }
}

/** Shows each belt running from its own physical attachments and driver, as rigid parts rebuilt only for a new route. */
class BeltVisuals {
  final project:ProjectDocumentSession;
  final robot:AssemblyRobot;
  final displays:Array<BeltDisplay> = [];
  final simulation:robotkit.simulation.Simulation;
  final driverPositions:Array<Float>;
  final scale:Float;
  // Display-only tolerance in millimetres, well below a pixel; physics retains its full precision.
  static inline final DISPLAY_TOLERANCE:Float = 0.01;
  public private(set) var updates:Int = 0;

  public function new(project:ProjectDocumentSession,
      robot:AssemblyRobot,
      simulation:robotkit.simulation.Simulation,
      belts:Array<SceneArtifactBeltVisual>) {
    this.project = project;
    this.robot = robot;
    this.simulation = simulation;
    driverPositions = [for (_ in 0...robot.model.joints.length) 0.0];
    var definition = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (definition == null || physical == null) throw "Belt visuals need a physical assembly";
    definition = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    scale = physical.metresPerUnit;
    for (visual in belts) {
      var attachments:Array<BeltAttachment> = [];
      for (wrap in visual.wraps) {
        var occurrence = [for (value in definition.occurrences) if (value.id == wrap.occurrence) value][0];
        var component = [for (value in definition.definitions) if (value.id == occurrence.definition) value][0];
        var connector = [for (value in component.connectors) if (value.name == wrap.connector) value][0];
        attachments.push({
          part: robot.part(project.assemblySceneId(wrap.occurrence)),
          x: connector.frame.x * scale,
          y: connector.frame.y * scale,
          z: connector.frame.z * scale
        });
      }
      var driver = [for (i in 0...robot.model.joints.length) if (robot.model.joints[i].id == visual.driverJoint) i][0];
      displays.push(new BeltDisplay(visual, robot.part(project.assemblySceneId(visual.occurrence)), attachments,
        driver));
    }
  }

  public function reset():Void {
    for (display in displays) {
      display.parts = null;
      display.phase = Math.NaN;
      project.scene.clearRuntimeGeometry(project.assemblySceneId(display.visual.occurrence));
    }
  }

  function frame(part:AssemblyPart, poses:Null<SimulationPresentationSnapshot>):AssemblyFrame {
    var link = poses?.linkPose(part.robotIndex, part.linkIndex);
    if (link == null) {
      var pose = simulation.linkPose(part.robotIndex, part.linkIndex);
      return AssemblyRobot.composeFrame(pose.position, pose.rotation, part.offset);
    }
    return AssemblyRobot.composeFrame(link.position, link.rotation, part.offset);
  }

  public function present(?poses:SimulationPresentationSnapshot):Void {
    // Belt phase needs only joint positions. A full robot snapshot would also copy sensors just
    // before the presentation path captures those same sensor streams for the world view.
    robot.runtime.copyJointPositionsInto(driverPositions);
    var moved:Map<String, Map<Int, Transform>> = new Map();
    var count = 0;
    for (display in displays) {
      var visual = display.visual;
      var inverseFrame = AssemblyFrames.inverse(frame(display.part, poses));
      var routeChanged = display.parts == null;
      for (i in 0...display.attachments.length) {
        var attachment = display.attachments[i];
        // The pulley centre in the belt's own frame, in display units.
        var connector = AssemblyFrames.translation(attachment.x, attachment.y, attachment.z);
        var local = AssemblyFrames.compose(inverseFrame,
          AssemblyFrames.compose(frame(attachment.part, poses), connector));
        var x = display.currentX[i] = local.x / scale;
        var y = display.currentY[i] = local.y / scale;
        if (display.parts != null && (Math.abs(x - display.route[i].x) > DISPLAY_TOLERANCE
          || Math.abs(y - display.route[i].y) > DISPLAY_TOLERANCE)) {
          routeChanged = true;
        }
      }
      var side = visual.wraps[visual.driverWrap].side;
      var phase = driverPositions[display.driver] * visual.wraps[visual.driverWrap].radius * side * visual.driverSign;
      phase -= visual.pitch * Math.floor(phase / visual.pitch);
      var phaseDelta = Math.abs(phase - display.phase);
      if (!routeChanged && Math.min(phaseDelta, visual.pitch - phaseDelta) <= DISPLAY_TOLERANCE) continue;
      var id = project.assemblySceneId(visual.occurrence), parts = display.parts;
      try {
        if (routeChanged || parts == null) {
          display.parts = null;
          parts = route(display, side);
          var meshes:Map<Int, GeometryData> = new Map();
          for (index in 0...parts.meshes.length) meshes.set(index, geometry(parts.meshes[index]));
          project.scene.setRuntimeGeometryParts(id, parts.meshes.length, meshes);
          display.parts = parts;
        }
      } catch (error:Exception) {
        forget(moved);
        throw error;
      }
      parts.moveTo(phase);
      moved.set(id, [for (index in 0...parts.placements.length) index => transform(parts.placements[index],
        display.part.center)]);
      display.phase = phase;
      count++;
    }
    if (count > 0) {
      try project.scene.setRuntimeGeometryPartTransforms(moved) catch (error:Exception) {
        forget(moved);
        throw error;
      }
      updates += count;
    }
  }

  /** A failed publication must be retried, even if the physical pose stays unchanged. */
  function forget(moved:Map<String, Map<Int, Transform>>):Void
    for (display in displays) if (moved.exists(project.assemblySceneId(display.visual.occurrence)))
      display.phase = Math.NaN;

  /** The belt's parts for where its attachments are now. */
  function route(display:BeltDisplay, side:Int):TimingBeltParts {
    var visual = display.visual, wraps:Array<BeltWrap> = [];
    for (i in 0...display.attachments.length) {
      var wrap = visual.wraps[i];
      wraps.push(new BeltWrap(display.currentX[i], display.currentY[i], wrap.radius, wrap.side));
    }
    var belt = new TimingBelt(machinekit.transmission.TimingBeltProfile.Custom("CUSTOM", visual.pitch, 0.0),
      visual.width,
      wraps);
    display.route = wraps;
    return new TimingBeltParts(belt, side, visual.thickness, scale);
  }

  static function geometry(mesh:BeltPartMesh):GeometryData {
    var result = new GeometryData();
    result.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, mesh.positions, mesh.vertexCount,
      12);
    result.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, mesh.normals, mesh.vertexCount, 12);
    result.setIndexBuffer(mesh.indices, mesh.indexCount);
    result.setBounds(mesh.minimum[0],
      mesh.minimum[1],
      mesh.minimum[2],
      mesh.maximum[0],
      mesh.maximum[1],
      mesh.maximum[2]);
    return result;
  }

  static function transform(placement:BeltPlacement, center:Array<Float>):Transform return Transform.identity()
    .set(0, placement.cos)
    .set(1, placement.sin)
    .set(4, -placement.sin)
    .set(5, placement.cos)
    .translated(placement.x - center[0], placement.y - center[1], -center[2]);
}

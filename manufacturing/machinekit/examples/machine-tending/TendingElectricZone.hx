import cadkit.modeling.AssemblyState;
import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import nativekit.sim.SimObject;
import robotkit.simulation.Simulation;
import spatialkit.Transform3;

/** The authored mill safety field, sampled from physical links and physically gripped stock. */
class TendingElectricZone implements std.Disposable {
  final world = new NativeCollisionWorld();
  final simulation:Simulation;
  final zone:Int;
  final links:Map<Int, Int> = [];
  final stock:Map<Int, {object:SimObject, body:Int}> = [];
  public function new(scene:TendingElectricSimScene,
      simulation:Simulation,
      fixtures:AssemblyState,
      objects:Map<Int, SimObject>) {
    this.simulation = simulation;
    var sensors = fixtures.definition.sensors;
    if (sensors == null) throw "Physical PLC needs the mill's authored robot zone";
    var selected = [for (sensor in sensors) if (sensor.kind == "robot_zone") sensor];
    if (selected.length != 1) throw "Physical PLC requires one authored mill robot zone";
    var sensor = selected[0],
      occurrence = sensor.occurrence,
      connector = sensor.connector;
    if (occurrence == null || connector == null) throw "Robot zone sensor requires occurrence and connector";
    var frame = fixtures.worldConnector(occurrence, connector),
      boxes:Array<Float> = sensor.zoneBoxes ?? throw new Exception("Missing zone boxes");
    zone = world.addBody(0);
    world.setBodyStatic(zone, true);
    world.setBodyPose(zone, pose(frame));
    for (i in 0...(boxes.length / 6).toInt()) {
      world.add(zone,
        new Transform3(boxes[i * 6] * 0.001, boxes[i * 6 + 1] * 0.001, boxes[i * 6 + 2] * 0.001, 0, 0, 0, 1),
        Box(boxes[i * 6 + 3] * 0.001, boxes[i * 6 + 4] * 0.001, boxes[i * 6 + 5] * 0.001));
    }
    var bodies:Array<Int> = [];
    for (shape in scene.blueprint.linkCollisionShapes) {
      var existingBody = links.get(shape.link);
      var body:Int;
      if (existingBody == null) {
        body = world.addBody(1);
        links.set(shape.link, body);
        bodies.push(body);
      } else {
        body = existingBody;
      }
      var object = world.add(body,
        Transform3.identity(),
        Convex(shape.shape.convexVertices()));
      world.setInflation(object, shape.shape.inflation);
    }
    for (slot => value in objects) {
      var object:SimObject = value, body = world.addBody(1);
      bodies.push(body);
      world.add(body, Transform3.identity(), Convex(object.shape.convexVertices().copy()));
      stock.set(slot, {object: object, body: body});
      world.setBodyRule(zone, body, Allow, Allowed);
    }
    for (i in 0...bodies.length) {
      for (j in i + 1...bodies.length) world.setBodyRule(bodies[i], bodies[j], Allow, Rigid);
    }
  }
  static function pose(f:AssemblyFrame):Transform3 return new Transform3(f.x * 0.001,
    f.y * 0.001,
    f.z * 0.001,
    f.qx,
    f.qy,
    f.qz,
    f.qw);
  public function clear(held:Array<Int>):Bool {
    for (link => value in links) {
      var p = simulation.linkPose(0, link);
      world.setBodyPose(value ?? throw new Exception('Missing link $link'),
        new Transform3(p.position[0],
        p.position[1],
        p.position[2],
        p.rotation[0],
        p.rotation[1],
        p.rotation[2],
        p.rotation[3]));
    }
    for (slot => entry in stock) {
      var value:{object:SimObject, body:Int} = entry, p = simulation.objectPose(value.object);
      world.setBodyPose(value.body, new Transform3(p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw));
      world.setBodyRule(zone, value.body, held.contains(value.object.handle.rawValue) ? Check : Allow, Allowed);
    }
    return world.violation(new CollisionMargins(2, 0.001)) == null;
  }
  public function dispose():Void world.dispose();
}

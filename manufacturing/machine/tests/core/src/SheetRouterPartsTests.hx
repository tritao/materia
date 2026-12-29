import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentValues;
import materia.machine.control.ControlCabinet;
import materia.machine.control.SafetyRelay;
import materia.machine.control.power.BrakeResistor;
import materia.machine.control.power.CircuitBreaker;
import materia.machine.control.power.Contactor;
import materia.machine.control.power.Vfd;
import materia.machine.milling.routing.AtcSpindle;
import materia.machine.milling.routing.Collet;
import materia.machine.milling.routing.DustShoe;
import materia.machine.milling.routing.Spoilboard;
import materia.machine.milling.routing.ToolFork;
import materia.machine.milling.routing.ToolHolder;
import materia.machine.milling.routing.ToolLengthSetter;
import materia.machine.milling.routing.ToolRack;
import materia.machine.milling.routing.VacuumBlower;
import materia.machine.milling.routing.VacuumTable;
import materia.machine.milling.routing.VacuumZoneValve;
import materia.machine.motion.BrakeServo;
import materia.machine.motion.CableChain;
import materia.machine.motion.LinearRailSystem;
import materia.machine.motion.PlanetaryReducer;
import materia.machine.motion.transmission.HelicalPinion;
import materia.machine.motion.transmission.HelicalRack;
import materia.machine.motion.transmission.PreloadedPinionMount;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.structural.LevelingFoot;

/** SR1 tests: engineering identities, assembly interfaces, recipes, and valid owned solids. */
class SheetRouterPartsTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, tol:Float, label:String):Void check(Math.isFinite(a) && Math.abs(a - b) <= tol,
    label + ': ' + a + ' vs ' + b);
  static function reject(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }
  public static function main():Void {
    final types = [
      PlanetaryReducer.recipeType(),
      CableChain.recipeType(),
      BrakeServo.recipeType(),
      HelicalRack.recipeType(),
      HelicalPinion.recipeType(),
      PreloadedPinionMount.recipeType(),
      AtcSpindle.recipeType(),
      ToolHolder.recipeType(),
      Collet.recipeType(),
      ToolFork.recipeType(),
      ToolRack.recipeType(),
      ToolLengthSetter.recipeType(),
      DustShoe.recipeType(),
      VacuumTable.recipeType(),
      Spoilboard.recipeType(),
      VacuumBlower.recipeType(),
      VacuumZoneValve.recipeType(),
      Vfd.recipeType(),
      BrakeResistor.recipeType(),
      Contactor.recipeType(),
      CircuitBreaker.recipeType(),
      SafetyRelay.recipeType(),
      ControlCabinet.recipeType(),
      LevelingFoot.recipeType()
    ];
    final direct:Array<AssumedCatalogComponent> = [
      PlanetaryReducer(),
      CableChain(),
      BrakeServo(),
      HelicalRack(),
      HelicalPinion(),
      PreloadedPinionMount(),
      AtcSpindle(),
      ToolHolder(),
      Collet(),
      ToolFork(),
      ToolRack(),
      ToolLengthSetter(),
      DustShoe(),
      VacuumTable(),
      Spoilboard(),
      VacuumBlower(),
      VacuumZoneValve(),
      Vfd(),
      BrakeResistor(),
      Contactor(),
      CircuitBreaker(),
      SafetyRelay(),
      ControlCabinet(),
      LevelingFoot()
    ];
    for (part in direct) {
      final partType = part.componentType();
      if (partType == null) throw 'missing component type for ${part.designation}';
      final copy = partType.create(part.values());
      check(part.designation == copy.designation, 'direct constructor identity ' + part.designation);
    }
    final registry = materia.machine.milling.routing.RoutingComponents.registry();
    materia.machine.control.ControlComponents.register(registry);
    for (type in types) {
      check(registry.has(type.id), 'registered ' + type.id);
      final p = type.create();
      final q = registry.byId(type.id).create(p.values());
      check(p.bom.partNumber == q.bom.partNumber && p.bom.valuesKey == q.bom.valuesKey, 'BOM rebuild ' + type.id);
      final assumed = cast(p, AssumedCatalogComponent);
      check(assumed.ratingsBasis == Assumed, 'assumed ' + type.id);
      check(p.connectors().length > 0, 'frames ' + type.id);
      println('SR1 geometry: ' + type.id);
      final g = p.geometry();
      check(g.valid(), 'valid geometry ' + type.id);
      check(g.volume() > 0, 'nonempty ' + type.id);
      g.close();
      check(p.bom.quantity == 1, 'BOM quantity ' + type.id);
      // An actual assembly decode must reconstruct the same recipe and frames.
      final assembly = materia.machine.assembly.MachineAssembly();
      assembly.addComponent('part', p);
      final rebuilt = materia.machine.assembly.MachineAssembly.decode(assembly.encode(), registry);
      check(rebuilt.billOfMaterials().lines().length == 1, 'assembly decode ' + type.id);
    }
    final beta = Math.acos(3 * Math.PI / 10);
    final values = ComponentValues().setNumber('helixAngle', beta);
    final pinion = HelicalPinion(values);
    final rack = HelicalRack(values);
    near(pinion.travelPerRevolution(), 100, 1e-9, '100 mm/rev normal-module reference');
    near(pinion.axialThrust(300), 300 * Math.tan(beta), 1e-9, 'axial thrust');
    final left = HelicalPinion(values.copy().setToken('hand', 'left'));
    near(left.axialThrust(300), -pinion.axialThrust(300), 1e-9, 'opposite hand thrust');
    near(rack.relation(pinion).ratio * 100, 2 * Math.PI, 1e-9, 'rack transmission');
    check(rack.relation(pinion).basis('stiffness') == Assumed, 'mesh stiffness assumption');
    check(pinion.contactRatio() > 1 && pinion.overlapRatio() > 0, 'continuous tooth contact');
    near(rack.length(), 100, 1e-9, 'rack joins at whole pitch');
    reject(() -> rack.relation(left), 'same-hand mismatch');
    reject(() -> rack.relation(HelicalPinion(ComponentValues().setNumber('normalModule', 2))),
      'module mismatch');
    reject(() -> HelicalPinion(ComponentValues().setNumber('helixAngle', Math.NaN)), 'nonfinite angle');
    reject(() -> HelicalPinion(ComponentValues().setNumber('bore', 100)), 'oversize bore');
    final mount = PreloadedPinionMount();
    near(mount.preload(), 490, 1e-9, 'spring moment balance');
    check(mount.resists(400) && !mount.resists(500), 'separating force bound');
    reject(() -> mount.preload(5), 'spring stroke bound');
    final reducer = PlanetaryReducer();
    near(reducer.jointTorque(2), 9.5, 1e-9, 'reducer output torque');
    near(reducer.backlashRadians(), Math.PI / 2160, 1e-12, 'arcmin to rad');
    near(reducer.outputDeflection(12), 0.001, 1e-12, 'torsional deflection');
    for (profile in ['HGH20CA', 'HGH25CA']) {
      final spec = LinearRailSystem.catalog().get(profile);
      final rating = LinearRailSystem.rating(spec);
      check(rating.source == 'Vallder' && !rating.original && rating.staticLoad > 0 && spec.ratings.length == 3,
        'sourced rail ratings ' + profile);
      final rail = LinearRailSystem.forProfile(profile, 1000, 2);
      check(rail.bom().lines().length == 2, 'rail/block BOM ' + profile);
      for (entry in rail.components()) {
        final g = entry.component.geometry();
        check(g.valid(), 'rail geometry ' + profile);
        g.close();
      }
    }
    final brake = BrakeServo();
    final brakeSpec = brake.motorBrakeSpec();
    if (brakeSpec == null) throw "missing brake spec";
    check(brakeSpec.holdingTorque() > brake.motor.rating.ratedTorque, 'brake holding torque');
    final largeBrake = BrakeServo(ComponentValues().setToken('power', '750'));
    final largeDrive = largeBrake.motorDrive();
    if (largeDrive == null) throw "missing 750 W drive";
    check(largeDrive.actuator("motor", "joint", 400, 1).drive == "servo", '750 W drive available');
    final chain = CableChain();
    final developed = chain.developedLength();
    for (pos in [0.0, 700.0, 1400.0, 2800.0]) {
      final path = chain.path(pos);
      final endpoint = path[path.length - 1];
      final frame = chain.movingFrame(pos);
      var measured = 0.0;
      near(endpoint.y, frame.y, 1e-9, 'chain follows moving end');
      near(endpoint.z, frame.z, 1e-9, 'chain return height');
      for (i in 1...path.length) {
        final a = path[i - 1];
        final b = path[i];
        measured += Math.sqrt(Math.pow(b.y - a.y, 2) + Math.pow(b.z - a.z, 2));
      }
      near(measured, developed, 0.1, 'constant chain length across travel');
    }
    for (position in [0.0, 2800.0]) {
      final posed = chain.geometryAt(position);
      check(posed.valid(), 'chain endpoint geometry ' + position);
      posed.close();
    }
    final clearance = chain.geometry(Envelope);
    check(clearance.valid(), 'chain travel envelope');
    clearance.close();
    reject(() -> chain.path(2801), 'chain travel exceeded');
    reject(() -> CableChain(ComponentValues().setNumber('fillArea', 1000)), 'chain fill exceeded');
    near(ToolHolder().connector('fork').frame.z, -8, 1e-9, 'fork supports flange underside');
    final holder = ToolHolder();
    final collet = Collet();
    final h = holder.geometry();
    final c = collet.geometry();
    final placed = c.translated(materia.cad.modeling.Vector(0,
      0,
      holder.connector('collet').frame.z - collet.connector('holder').frame.z));
    c.close();
    final overlap = h.intersect(placed);
    check(overlap.isEmpty(), 'ER32 collet fits holder seat without interference');
    overlap.close();
    h.close();
    placed.close();
    final toolRack = ToolRack();
    final setter = ToolLengthSetter();
    near(toolRack.pocketFrame(7).x - toolRack.pocketFrame(0).x, 770, 1e-9, 'fork pitch frames');
    near(setter.connector('trigger').frame.z, 57.5, 1e-9, 'setter trigger frame');
    reject(() -> toolRack.pocketFrame(8), 'rack pocket bound');
    final spindle = AtcSpindle();
    check(spindle.releaseForce() > spindle.n('clampForce'), 'pneumatic release capacity');
    final vacuum = VacuumTable();
    check(vacuum.zoneCount() == 6, 'six isolated zones');
    check(vacuum.zoneValve(0).port('outlet').kind == Vacuum, 'zone isolation valve');
    final parts:Array<{id:String, part:AssumedCatalogComponent}> = [
      {id: 'spindle', part: spindle},
      {id: 'vfd', part: Vfd()},
      {id: 'rack', part: toolRack},
      {id: 'vacuum', part: vacuum},
      {id: 'setter', part: setter}
    ];
    for (i in 0...vacuum.zoneCount()) parts.push({id: 'zone' + i, part: vacuum.zoneValve(i)});
    final cabinet = ControlCabinet.forParts(parts);
    check(cabinet.parameterCount('inputs') == 23
      && cabinet.parameterCount('outputs') == 12 && cabinet.parameterCount('analogOutputs') == 1,
      'cabinet counts each physical I/O owner once');
    final straightPinion = SpurGear(2, 20, 20);
    final straightRack = Rack(2, 20, 20);
    near(straightPinion.pitchDiameter, 40, 1e-9, 'existing spur pitch unchanged');
    near(Rack.relation(straightPinion,
      straightRack, 1).ratio, 0.05, 1e-12, 'existing straight-rack relation unchanged');
    for (profile in ['MGN12C', 'MGN12H', 'MGN9C', 'HGH15CA']) {
      check(LinearRailSystem.catalog().exists(profile),
        'existing rail row retained ' + profile);
    }
    near(Spoilboard().permeabilityM2(), 1e-12, 1e-20, 'spoilboard SI permeability');
    reject(() -> AtcSpindle(ComponentValues().setNumber('releaseBore', 32)), 'undersized release cylinder');
    reject(() -> PlanetaryReducer(ComponentValues().setNumber('efficiency', 1.1)),
      'reducer efficiency above one');
    reject(() -> VacuumTable(ComponentValues().setInteger('columns', 0)), 'empty vacuum zone layout');
    reject(() -> ToolHolder(ComponentValues().setNumber('colletBore', 50)), 'holder collet bore consumes wall');
    reject(() -> ControlCabinet.forParts([{id: 'same', part: spindle}, {id: 'same', part: setter}]),
      'duplicate cabinet ids');
    println('Sheet router SR1 parts: ' + assertions + ' assertions passed');
  }
}

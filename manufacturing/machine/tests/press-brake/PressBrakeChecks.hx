import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.process.AirBending;
import materia.machine.assembly.MachineAssembly;
import materia.machine.pressbrake.GaugeFinger;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolProfiles;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.PressEnvelope;
import materia.machine.pressbrake.planning.PressGeometry;
import std.process.Environment;

/** Check the installed press's joint tree, coupled ram and physical tool datums. P1-P5 sequence planning
 * (`BendSequenceChecks`) runs as its own test groups.
 */
class PressBrakeChecks {
  public static function main():Void run();

  public static function run():Void {
    final args = Environment.arguments();
    if (args.contains("--integrity") || args.contains("--integrity-rest")) {
      final report = materia.machine.assembly.AssemblyIntegrity.check(PressBrake(),
        args.contains("--integrity-rest") ? {floorZ: 0, sweepStates: []} : {floorZ: 0});
      for (error in report.errors()) trace('${error.code}: ${error.message}');
      report.require();
      trace('Press integrity passed (${report.statesChecked} states)');
      return;
    }
    final frame = PressFrame();
    final seams = frame.seams().require();
    if (seams.length < frame.weldment().joints.length) throw "Press frame has unverified welded joints";
    final framePart = frame.geometry();
    final frameValid = CadKit.shapeValidChecked(framePart.shape.borrowHandle()) != 0 && framePart.volume() > 0;
    framePart.close();
    if (!frameValid) throw "Press frame weldment has invalid native geometry";
    BendSetupChecks.run();
    BendRegistrationChecks.run();
    SingleBendSetupChecks.run();
    PrismCollisionChecks.run();
    SheetPrismChecks.run();
    BendPrismChecks.run();
    PressCollisionGeometryChecks.run();
    PressContactChecks.run();
    BendToolSupportChecks.run();
    GripChecks.run();
    BendSequenceFailureChecks.run();
    final recipeFixture = MachineAssembly();
    recipeFixture.addComponent("finger", GaugeFinger());
    recipeFixture.addComponent("base", GaugeFinger());
    recipeFixture.addMateOnAxis("contact-hinge", "revolute", "base", "mount", "finger", "mount", {
      axis: AssemblyVector(-1, 0, 0),
      value: 0,
      limits: {
        lower: -GaugeFinger.DROP_ANGLE,
        upper: 0,
        velocity: null,
        effort: null,
        overtravel: GaugeFinger.OVERTRAVEL
      }
    });
    recipeFixture.setPassive("contact-hinge");
    recipeFixture.setJointStop("contact-hinge", GaugeFinger.stopResponse());
    recipeFixture.addSwitch("contact-observed", "contact-hinge", GaugeFinger.contactWindow(), 0);
    final pressRegistry = materia.machine.pressbrake.PressBrakeComponents.registry();
    final rebuilt = MachineAssembly.decode(recipeFixture.encode(), pressRegistry);
    rebuilt.addTo(AssemblyModel("mm"), "");
    final invalidObserved = MachineAssembly.decode(recipeFixture.encode(), pressRegistry);
    invalidObserved.addSwitch("outside-observed", "contact-hinge", {
      lower: GaugeFinger.OVERTRAVEL * 2,
      upper: GaugeFinger.OVERTRAVEL * 3,
      velocity: null,
      effort: null
    }, 0);
    var rejectedObservation = false;
    try invalidObserved.addTo(AssemblyModel("mm"), "") catch (_:Exception) rejectedObservation = true;
    if (!rejectedObservation) throw "Switch outside declared observed travel was accepted";
    final stopped = rebuilt.describe().mechanical.joints[0].stop;
    if (stopped == null) throw "Saved contact hinge lost its mechanical stop";
    near(stopped.timeConstantSec, GaugeFinger.stopResponse().timeConstantSec, "Saved contact hinge stop response");
    final contact = rebuilt.components()[0].component.simulationContact();
    if (contact == null || contact.filter != materia.project.SceneContactFilter.PairsAndEnvironment)
      throw "Saved gauge finger lost its authored contact surface";
    near(contact.contactTimeConstant, GaugeFinger.stopResponse().timeConstantSec,
      "Saved gauge finger contact compliance");
    final tallest = ToolLayout(1600, [
      ToolStation("four-V", ToolRow([ToolSegment(Punch(ToolingCatalogue.gooseneck()), 200)], []),
        ToolRow([ToolSegment(FourV(ToolingCatalogue.fourV(), 0), 200)], []), 700)
    ]);
    for (variant in 0...4) {
      final withR = variant != 0;
      final press = PressBrake(withR, variant == 2 ? tallest : null, null, variant == 3 ? 30 : 300);
      press.validate();
      materia.machine.assembly.AssemblyIntegrity.check(press, {floorZ: 0, sweepStates: []}).require();
      // Tooling is removable. Independent travel extremes include tool crashes; service travel is checked bare.
      final service = PressBrake(withR, press.toolLayout, null, press.fingerHalfSpacing, false);
      materia.machine.assembly.AssemblyIntegrity.check(service,
        {floorZ: 0, sweepStates: serviceStates(service)}).require();
      if (variant == 1) {
        final crash:Map<String, Float> = ["Y1" => press.stroke, "X" => 400.0];
        final unsafe = materia.machine.assembly.AssemblyIntegrity.check(press, {floorZ: 0, sweepStates: [crash]});
        var detected = false;
        for (error in unsafe.errors()) {
          if (error.code != "integrity.sweep") throw error.message;
          detected = true;
        }
        if (!detected) throw "Unrestricted full ram stroke must report the installed tool crash";
      }
      final geometry = PressGeometry.of(press);
      final reference = PressGeometryChecksFixture.reference(press.toolLayout, withR, press.fingerHalfSpacing);
      near(geometry.bedLength, reference.bedLength, "Derived bed length");
      near(geometry.bedTopHeight, reference.bedTopHeight, "Derived bed top");
      near(geometry.openHeight, reference.openHeight, "Derived open mount separation");
      near(geometry.throatY, reference.throatY, "Derived throat plane");
      near(geometry.capacityN, reference.capacityN, "Declared frame capacity");
      near(geometry.ramTravel.upper, reference.ramTravel.upper, "Derived ram stroke");
      near(geometry.backgaugeX.upper, reference.backgaugeX.upper, "Derived X travel");
      near(geometry.backgaugeR.upper, reference.backgaugeR.upper, "Derived R travel");
      checkEnvelope(geometry.ramEnvelope, reference.ramEnvelope, "Derived ram bounds");
      for (i in 0...geometry.fingers().length) {
        checkEnvelope(geometry.fingers()[i], reference.fingers()[i],
          "Derived finger bounds");
      }
      for (i in 0...geometry.fingerContacts().length) {
        final actual = geometry.fingerContacts()[i];
        final expected = reference.fingerContacts()[i];
        if (actual.id != expected.id) throw "Derived finger contact identity";
        near(actual.x, expected.x, "Derived finger contact lateral setup");
        near(actual.y, expected.y, "Derived finger contact zero X");
        near(actual.z, expected.z, "Derived finger contact zero R");
      }
      for (station in geometry.stations()) {
        final expected = reference.station(station.id);
        near(station.dieTopHeight, expected.dieTopHeight, "Derived die top");
        near(station.punchLineY, expected.punchLineY, "Derived punch line");
        near(station.openTipHeight, expected.openTipHeight, "Derived open tool gap");
      }
      checkCapacityAndFrame(press, geometry);
      for (entry in press.components()) {
        final part = entry.component.geometry();
        final valid = CadKit.shapeValidChecked(part.shape.borrowHandle()) != 0 && part.volume() > 0;
        part.close();
        if (!valid) throw 'Press component "${entry.id}" has invalid or empty native geometry';
      }
      var bomQuantity = 0;
      for (line in press.billOfMaterials().lines()) bomQuantity += line.quantity;
      if (bomQuantity < press.components().length) throw "Press BOM loses components";
      final model = AssemblyModel("mm");
      press.addTo(model, "");
      final definition = model.definition("press-brake");
      for (name in ["fingerLeft", "fingerRight"]) {
        final joints = [for (joint in definition.joints) if (joint.id == '$name-hinge') joint];
        if (joints.length != 1 || joints[0].passive != true || joints[0].driven == true)
          throw 'Press finger "$name" lost physical joint ownership';
        final lower = joints[0].limits.lower;
        final overtravel = joints[0].limits.overtravel;
        if (lower == null || overtravel == null) throw 'Press finger "$name" lost its mechanical bounds';
        near(lower, -GaugeFinger.DROP_ANGLE, "Declared finger drop travel");
        near(overtravel, GaugeFinger.OVERTRAVEL, "Declared finger observation margin");
      }
      for (name in ["Y1", "Y2"]) {
        final joints = [for (joint in definition.joints) if (joint.id == name) joint];
        if (joints.length != 1 || joints[0].stop == null) throw 'Ram "$name" lost its hard-cap response';
        final stop = joints[0].stop;
        if (stop.timeConstantSec <= 0 || Math.abs(stop.dampingRatio - 1) > 1e-12)
          throw "Ram stops need a positive critical response";
      }
      final switches = definition.sensors;
      if (switches == null) throw "Press lost its measured switches";
      for (id in ["ram-top", "ram-speed-change", "ram-bottom", "fingerLeft-contact", "fingerRight-contact"]) {
        final found = [for (sensor in switches) if (sensor.id == id && sensor.kind == "joint_switch") sensor];
        if (found.length != 1) throw 'Press lost measured switch "$id"';
        if (id == "fingerLeft-contact" || id == "fingerRight-contact") {
          final low = found[0].windowLower;
          final high = found[0].windowUpper;
          if (low == null || high == null) throw 'Finger switch "$id" lost its coordinate window';
          near(low, -GaugeFinger.SWITCH_WINDOW, "Finger contact begins near the raised stop");
          near(high, GaugeFinger.OVERTRAVEL, "Finger contact includes allowed upper-stop compression");
        }
      }
      var hydraulicCount = 0;
      var installedForce = 0.0;
      if (definition.actuators != null) {
        for (actuator in definition.actuators) {
          final drive = actuator.cylinder;
          if (drive != null) {
            if (drive.control is Hydraulic(_, _, _, changePoint)) {
              hydraulicCount++;
              installedForce += actuator.maxEffort;
              near(drive.pressurePa, press.supplyPressurePa, "Installed hydraulic pressure");
              near(changePoint, press.phaseSpeeds.changePoint, "Installed change travel");
              if (drive.channelA != "ramValve/coilA" || drive.channelB != "ramValve/coilB" || drive.extendSign != 1)
                throw "Press cylinder lost its common directional valve or downward guide alignment";
            }
          }
        }
      }
      if (hydraulicCount != 2) throw "Press needs both installed hydraulic cylinder drives";
      near(installedForce, press.capacityN, "Regulated force respects the assumed frame capacity");
      final state = AssemblyState(definition);
      for (travel in [0.0, 37, press.stroke]) {
        state.setJoint("Y1", travel);
        state.setJoint("X", travel * 5);
        state.setJoint("depth", travel);
        if (withR) state.setJoint("R", travel * 1.2);
        state.forwardKinematics();
        near(state.worldPose("guideLeft").z, press.bedHeight + press.openHeight + 30 - travel, "Left ram guide");
        near(state.worldPose("guideRight").z, state.worldPose("guideLeft").z, "Torsion-bar equality");
        near(state.worldConnector("ram", "tool-mount").z, press.bedHeight + press.openHeight - travel, "Ram mount");
        near(state.worldConnector("fingerLeft", "contact").y, travel * 5, "Backgauge distance");
        near(state.worldConnector("fingerRight", "contact").z, press.gaugeBaseHeight + (withR ? travel * 1.2 : 0),
          "Backgauge lift");
        near(state.worldPose("depthStop").z, press.bedHeight + press.openHeight - travel, "Independent depth stop");
      }
    }
    trace("Press brake assembly checks passed");
  }

  /** Add interior X/R combinations: their independent extrema alone can miss a crossing behind the bed. */
  public static function serviceStates(press:PressBrake):Array<Map<String, Float>> {
    final model = AssemblyModel("mm");
    press.addTo(model, "");
    final definition = model.definition("service");
    final states = materia.machine.assembly.AssemblyIntegrity.sweepStates(definition);
    if (press.withR) {
      for (x in [0.25, 0.5, 0.75]) {
        for (r in [0.25, 0.5, 0.75, 1.0])
          states.push(["X" => press.gaugeTravel * x, "R" => press.gaugeRTravel * r]);
      }
    }
    return states;
  }

  static function checkCapacityAndFrame(press:PressBrake, geometry:PressGeometry):Void {
    final process = AirBending();
    for (station in press.toolLayout.stations()) {
      final prediction = process.predict(SheetDemoParts.materialA(), station.processTooling(), Math.PI / 2,
        geometry.bedLength);
      if (prediction.force * 1000 > geometry.capacityN) throw "Full-bed material-A bend exceeds frame capacity";
      final contact = geometry.station(station.id);
      if (prediction.depth > geometry.ramTravel.upper - (contact.openTipHeight - contact.dieTopHeight))
        throw "Installed tool stack cannot reach the predicted bending depth";
    }
    var tallestPunch = 0.0;
    var tallestDie = 0.0;
    for (profile in ToolProfiles.catalogueProfiles()) {
      if (ToolProfiles.isPunch(profile)) tallestPunch = Math.max(tallestPunch, ToolProfiles.height(profile));
      else tallestDie = Math.max(tallestDie, ToolProfiles.height(profile));
    }
    if (tallestPunch + tallestDie >= geometry.openHeight - geometry.ramTravel.upper)
      throw "Tallest catalogue tooling consumes the structural mount opening";
    for (sheet in [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ]) {
      // These demo descendants are rectangular and all nested hinges are parallel. The
      // straight-leg plus outer bend-arc length bounds vertical/rearward reach at every angle.
      var reach = sheet.thickness();
      for (wall in sheet.walls()) reach = Math.max(reach, sheet.thickness() + branchReach(sheet, wall.id));
      final root = sheet.walls()[0];
      var rear = 0.0;
      for (segment in root.outline.loops()[0]) {
        if (!segment.isLine()) throw "Demo frame bound needs straight root edges";
        rear = Math.max(rear, Math.max(segment.start.x, segment.end.x));
      }
      if (rear + reach >= geometry.throatY) throw "Demo swing envelope reaches the rear throat plane";
      for (station in geometry.stations()) {
        if (station.dieTopHeight + reach >= geometry.ramEnvelope.minZ - geometry.ramTravel.upper)
          throw "Demo swing envelope reaches the ram beam within its stroke";
      }
      if (rear + reach > geometry.backgaugeX.upper - geometry.backgaugeX.lower)
        throw "Demo rearward envelope exceeds the backgauge range";
    }
  }

  static function branchReach(sheet:Sheet, wall:Int):Float {
    for (bend in sheet.bends()) {
      if (bend.wallB == wall) {
        final outline = sheet.wall(wall).outline;
        if (outline.loops().length != 1 || outline.loops()[0].length != 4 || bend.edgeB.span.start.x != 0
          || bend.edgeB.span.end.x != 0) {
          throw "Demo frame bound needs rectangular descendants hinged at x=0";
        }
        for (segment in outline.loops()[0]) {
          if (!segment.isLine()) throw "Demo frame bound needs straight child edges";
        }
        for (incoming in sheet.bends()) {
          if (incoming.wallB == bend.wallA) {
            final a = incoming.edgeB.span;
            final b = bend.edgeA.span;
            final cross = (a.end.x - a.start.x) * (b.end.y - b.start.y) - (a.end.y - a.start.y) * (b.end.x - b.start.x);
            if (Math.abs(cross) > 1e-9 * a.length() * b.length()) throw "Demo frame bound needs parallel nested hinges";
          }
        }
        return branchReach(sheet, bend.wallA) + outline.segment(0, 0).length() + sheet.bendAllowance(bend)
          + Math.abs(bend.angle) * sheet.thickness();
      }
    }
    return 0;
  }

  static function checkEnvelope(actual:PressEnvelope, expected:PressEnvelope, label:String):Void {
    near(actual.minX, expected.minX, label);
    near(actual.minY, expected.minY, label);
    near(actual.minZ, expected.minZ, label);
    near(actual.maxX, expected.maxX, label);
    near(actual.maxY, expected.maxY, label);
    near(actual.maxZ, expected.maxZ, label);
  }

  public static function near(actual:Float, expected:Float, label:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-6) throw '$label: $actual instead of $expected';
  }
}

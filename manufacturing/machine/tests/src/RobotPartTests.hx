import CadKit;
import MachineKitTestSupport.annulus;
import MachineKitTestSupport.bounds;
import MachineKitTestSupport.check;
import MachineKitTestSupport.checkOverlap;
import MachineKitTestSupport.connectorNames;
import MachineKitTestSupport.near;
import MachineKitTestSupport.placedAt;
import MachineKitTestSupport.solid;
import MachineKitTestSupport.throws;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.InstancePath;
import materia.machine.component.ComponentDetail;
import materia.machine.document.MachineKitRecipes;
import materia.machine.robotics.ArmJoint;
import materia.machine.robotics.ArmLink;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.Pedestal;
import materia.machine.robotics.RobotFlange;
import materia.project.SceneArtifact;
import std.test.Shards;

/** Robot arm joints, links, flanges and pedestals. */
class RobotPartTests {
  public static function armParts():Void {
    final joint = ArmJoint(100, 70);
    check(connectorNames(joint) == "stator,rotor", "a joint module has a stator and a rotor");
    near(joint.connector("rotor").frame.z, 70, "the rotor face sits at the module length");
    final flange = RobotFlange(31.5);
    final last = ArmJoint(55, 40, flange);
    check(connectorNames(last) == "stator,tool", "a flanged module ends in a tool connector");
    near(last.connector("tool").frame.z, 40 + flange.thickness, "the tool connector sits on the flange plate");
    throws(() -> ArmJoint(40, 40, flange), "too narrow");
    throws(() -> ArmJoint(0, 40), "positive diameter and length");
    final link = ArmLink(320, 80, 5, 100, PlusX, MinusX, 90);
    near(link.connector("end").frame.z, 320, "a lateral end joint stays at the tube end");
    near(link.connector("end").frame.x, 45, "a lateral end joint is centred on the tube end");
    near(ArmLink(90, 90, 5, 100, PlusZ, PlusZ, 70).connector("end").frame.z,
      90,
      "an axial end joint sits on the tube end");
    throws(() -> ArmLink(8, 80, 5, 100, PlusZ, PlusZ, 0), "wall thinner");
    throws(() -> ArmLink.axisFromToken("+Y"), "Unknown arm axis");
    final rebuilt = ArmLink.recipeType().create(link.values());
    check(rebuilt.designation == link.designation, "an arm link rebuilds from its recipe values");
    check(ArmJoint.recipeType().create(last.values()).designation == last.designation,
      "a flanged joint module rebuilds from its recipe values");
    final solid = link.geometry();
    check(solid.valid() && solid.solidCount() == 1, "an arm link is one solid");
    solid.close();
  }

  public static function robotics():Void {
    final flange = RobotFlange(50);
    check(flange.designation == "ISO9409-STYLE-50-4-M6", "robot flange designation");
    check(flange.boltCount == 4, "robot flange ISO bolt count");
    check(flange.mountScrew == "M6", "robot flange mount screw size");
    near(flange.boltCircleDiameter, 50, "robot flange pitch circle");
    near(flange.pilotDiameter, 31.5, "robot flange pilot diameter");
    near(flange.pinDiameter, 6, "robot flange pin diameter");
    near(flange.flangeDiameter, 70, "robot flange outer diameter");
    near(flange.thickness, 9, "robot flange thickness");
    near(flange.pilotHeight, 3, "robot flange pilot height");
    final small = RobotFlange(31.5);
    check(small.designation == "ISO9409-STYLE-31.5-4-M5", "smallest ISO flange designation");
    near(small.pilotDiameter, 20, "31.5 flange pilot");
    near(small.pinDiameter, 5, "31.5 flange pin");
    final large = RobotFlange(80);
    check(large.boltCount == 6 && large.mountScrew == "M8", "80 flange uses 6 x M8");
    check(RobotFlange(50, 6).designation == "FLANGE-50-6-M6", "non-standard bolt count drops the ISO prefix");
    throws(() -> RobotFlange(-1), "positive diameter");
    throws(() -> RobotFlange(45), 'Unknown ISO 9409-1 flange size "45"');
    throws(() -> RobotFlange(50, 2), "at least 3 bolts");
    throws(() -> RobotFlange(50, 12), "too many bolts for its pitch circle");

    final envelope = flange.geometry(Envelope);
    solid(envelope, "robot flange envelope");
    final envelopeVolume = envelope.volume();
    near(envelopeVolume, Math.PI * 35 * 35 * 9 + Math.PI * 15.75 * 15.75 * 3, "robot flange envelope volume");
    envelope.close();
    final preview = flange.geometry();
    solid(preview, "robot flange preview");
    near(envelopeVolume - preview.volume(), Math.PI * (4 * 3.3 * 3.3 + 3 * 3) * 9, "robot flange bolt and pin holes");
    final flangeBox = bounds(preview);
    near(flangeBox.minZ, -9, "robot flange plate behind its face");
    near(flangeBox.maxZ, 3, "robot flange pilot boss in front of its face");
    preview.close();
    near(flange.connector("bolt1").frame.x, 25, "robot flange bolt1 x");
    near(flange.connector("bolt2").frame.y, 25, "robot flange bolt2 y");
    near(flange.connector("face").frame.z, 0, "robot flange face connector");
    final pin = flange.pinPoint();
    final flangeX = AssemblyFrames.transformVector(flange.connector("face").frame, 1, 0, 0);
    near(flangeX.x, pin.x / 25, "flange X points toward locating pin X");
    near(flangeX.y, pin.y / 25, "flange X points toward locating pin Y");

    final eoat = EndEffectorPlate(flange);
    final plateX = AssemblyFrames.transformVector(eoat.connector("robot").frame, 1, 0, 0);
    near(plateX.x, flangeX.x, "adapter mount X follows flange pin");
    near(plateX.y, flangeX.y, "adapter mount Y follows flange pin");
    check(eoat.designation == "EOAT-50-9-4xM5-PCD70.5", "end effector plate designation");
    near(eoat.thickness, flange.thickness, "end effector plate default thickness");
    // Default tool circle: flange bolt circle + flange head + tool head + 2 mm web.
    near(eoat.toolBoltCircleDiameter, 50 + 10 + 8.5 + 2, "end effector tool bolt circle clears the flange heads");
    near(eoat.diameter, 70.5 + 8.5 + 2, "end effector plate grows to carry the tool bolts");
    final eoatEnvelope = eoat.geometry(Envelope);
    solid(eoatEnvelope, "end effector plate envelope");
    final eoatEnvelopeVolume = eoatEnvelope.volume();
    near(eoatEnvelopeVolume, Math.PI * 40.5 * 40.5 * 9, "end effector plate envelope volume");
    eoatEnvelope.close();
    final eoatPreview = eoat.geometry();
    solid(eoatPreview, "end effector plate preview");
    // Every hole removes its own full volume: the pilot recess (31.7 x 3.2 deep), 4 flange bolt
    // holes (6.6), the pin hole (6.2), and 4 tool bolt holes (5.5), none overlapping.
    near(eoatEnvelopeVolume - eoatPreview.volume(),
      Math.PI * (15.85 * 15.85 * 3.2 + (4 * 3.3 * 3.3 + 3.1 * 3.1 + 4 * 2.75 * 2.75) * 9),
      "end effector plate tool bolt holes remove material");
    eoatPreview.close();
    throws(() -> EndEffectorPlate(flange, 5), "must be thicker than the flange's pilot boss");
    throws(() -> EndEffectorPlate(flange, null, 30), "must clear the flange's pilot recess");
    throws(() -> EndEffectorPlate(flange, null, 50), "must clear the flange's bolt holes");
    throws(() -> EndEffectorPlate(flange, null, 70.5, 40), "too close together");
    near(eoat.connector("tool").frame.z, eoat.thickness, "end effector plate tool connector");

    // Flange -> plate: the plate stacks on the flange face, the pilot boss sits in its recess.
    final plateModel = AssemblyModel();
    flange.addTo(plateModel, "flange");
    eoat.addTo(plateModel, "plate");
    plateModel.mate("tool-mount", "fixed", "flange", "face", "plate", "robot");
    final platePose = plateModel.pose("plate");
    near(platePose.z, 0, "plate sits on the flange face");
    checkOverlap(flange.geometry(), placedAt(eoat.geometry(), platePose), 0, "flange and plate stack without overlap");
    // A plate without the recess would overlap exactly the boss: the boss engages the recess.
    checkOverlap(flange.geometry(Envelope),
      placedAt(eoat.geometry(Envelope), platePose),
      Math.PI * 15.75 * 15.75 * 3,
      "flange pilot boss reaches into the plate");

    final pedestal = Pedestal(flange, 300);
    check(pedestal.designation == "PEDESTAL-50-D70x300-B14-A102-G0x5.6x4-F0x0-C0", "pedestal designation");
    near(pedestal.columnDiameter, 70, "pedestal column defaults to the flange diameter");
    check(pedestal.floorMountScrew == "M10", "pedestal floor screw size");
    near(pedestal.floorBoltCircleDiameter, 70 + 2 * 16, "pedestal floor bolt circle");
    near(pedestal.baseDiameter, 102 + 2 * 16, "pedestal base diameter");
    // Floor screw heads (16 mm) clear the column and stay on the base.
    check(pedestal.floorBoltCircleDiameter / 2 - 8 >= pedestal.columnDiameter / 2 + 1,
      "floor bolt heads clear the column");
    check(pedestal.floorBoltCircleDiameter / 2 + 8 <= pedestal.baseDiameter / 2, "floor bolt heads stay on the base");
    throws(() -> Pedestal(flange, 15), "must clear the flange's pilot boss");
    throws(() -> Pedestal(flange, 300, 55), "wider than the flange bolt circle plus a screw head");
    final pedestalEnvelope = pedestal.geometry(Envelope);
    solid(pedestalEnvelope, "pedestal envelope");
    pedestalEnvelope.close();
    final pedestalPreview = pedestal.geometry();
    solid(pedestalPreview, "pedestal preview");
    pedestalPreview.close();
    near(pedestal.connector("top").frame.z, 300, "pedestal top connector");
    near(AssemblyFrames.transformVector(pedestal.connector("top").frame, 0, 1, 0).z,
      -1,
      "pedestal top points into the pedestal");
    final detailedPedestal = Pedestal(flange,
      300,
      70,
      4,
      {
        baseThickness: 18,
        anchorCircleDiameter: 120,
        gussetHeight: 80,
        gussetThickness: 6,
        gussetCount: 4,
        levelingFootDiameter: 24,
        levelingFootHeight: 6,
        cablePathDiameter: 20
      });
    check(detailedPedestal.designation == "PEDESTAL-50-D70x300-B18-A120-G80x6x4-F24x6-C20",
      "detailed pedestal designation");
    final pedestalRoundTrip = Pedestal.recipeType().create(pedestal.values());
    check(pedestalRoundTrip.designation == pedestal.designation, "pedestal designation survives a recipe round trip");
    near(detailedPedestal.baseThickness, 18, "detailed pedestal base thickness");
    near(detailedPedestal.floorBoltCircleDiameter, 120, "detailed pedestal anchor circle");
    near(detailedPedestal.anchorHoleDiameter, 11, "detailed pedestal anchor hole");
    near(detailedPedestal.gussetHeight, 80, "detailed pedestal gusset height");
    near(detailedPedestal.levelingFootHeight, 6, "detailed pedestal foot height");
    near(detailedPedestal.cablePathDiameter, 20, "detailed pedestal cable path");
    final detailedEnvelope = detailedPedestal.geometry(Envelope);
    final detailedPreview = detailedPedestal.geometry();
    solid(detailedEnvelope, "detailed pedestal envelope");
    solid(detailedPreview, "detailed pedestal preview");
    near(bounds(detailedEnvelope).minZ, -6, "detailed pedestal feet extend below floor");
    check(detailedPreview.volume() < detailedEnvelope.volume(), "detailed pedestal machining features");
    check(detailedPedestal.connector("cablePath") != null, "detailed pedestal cable connector");
    check(detailedPedestal.connector("anchor1").role == Mount, "detailed pedestal anchor connector");
    near(detailedPedestal.connector("floor").frame.z, -6, "detailed pedestal floor connector");
    for (point in detailedPedestal.floorBoltPattern()) {
      final holeVolume =
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(detailedPedestal.anchorHoleDiameter
        / 2,
        detailedPedestal.baseThickness + 0.1,
        detailedPedestal.gussetHeight + 0.1,
        point.x,
        point.y));
      final gussetOverlap = detailedPreview.intersect(holeVolume);
      holeVolume.close();
      near(gussetOverlap.volume(), 0, "pedestal gussets clear the anchor-hole envelope", 1e-6);
      gussetOverlap.close();
    }
    detailedPreview.close();
    detailedEnvelope.close();
    final pedestalBom = detailedPedestal.billOfMaterials(40);
    check(pedestalBom.quantity(detailedPedestal.bom.partNumber) == 1, "pedestal BOM body");
    check(pedestalBom.quantity(detailedPedestal.floorMountScrewPart(40).designation) == 4, "pedestal anchor BOM");
    throws(() -> Pedestal(flange, 300, 70, 4, {baseThickness: 300}), "below its height");
    throws(() -> Pedestal(flange, 300, 70, 4, {anchorCircleDiameter: 80}), "clear the column");
    throws(() -> Pedestal(flange, 300, 70, 4, {cablePathDiameter: 32}), "pilot recess diameter");

    // Pedestal -> flange: the flange turns over onto the top face, its boss in the top recess.
    final pedestalModel = AssemblyModel();
    pedestal.addTo(pedestalModel, "pedestal");
    flange.addTo(pedestalModel, "flange");
    pedestalModel.mate("robot-mount", "fixed", "pedestal", "top", "flange", "face");
    final flangePose = pedestalModel.pose("flange");
    final mountedFlange = placedAt(flange.geometry(), flangePose);
    final mountedBox = bounds(mountedFlange);
    near(mountedBox.minZ, 300 - 3, "flange pilot boss drops into the pedestal");
    near(mountedBox.maxZ, 300 + 9, "flange plate sits on the pedestal top");
    // The flange turns over about X, so its pin (and pedestal's matching hole) lands at -y.
    final pinWorld = AssemblyFrames.transformPoint(flangePose, flange.pinPoint().x, flange.pinPoint().y, 0);
    near(pinWorld.x, flange.pinPoint().x, "flange pin x on the pedestal");
    near(pinWorld.y, -flange.pinPoint().y, "flange pin y mirrored on the pedestal");
    near(pinWorld.z, 300, "flange pin on the pedestal top face");
    checkOverlap(mountedFlange, pedestal.geometry(), 0, "flange and pedestal stack without overlap");
    checkOverlap(placedAt(flange.geometry(Envelope), flangePose),
      pedestal.geometry(Envelope),
      Math.PI * 15.75 * 15.75 * 3,
      "flange pilot boss reaches into the pedestal");
  }
}

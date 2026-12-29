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
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.InstancePath;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameterType;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewHand;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.LinearGuideSystem;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.structural.Angle;
import materia.machine.structural.Channel;
import materia.machine.structural.FlatBar;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.FrameAssembly.FrameEndCut;
import materia.machine.structural.LinearAxis;
import materia.machine.structural.RectTube;
import materia.machine.structural.RoundTube;
import materia.machine.structural.TSlotExtrusion;
import materia.project.SceneArtifact;
import materia.machine.testing.PickingStationFixture.PickingStationConfigFixture;
import materia.machine.testing.PickingStationFixture.StorageRackFixture;
import materia.machine.testing.PickingStationPartsFixture.PickingStationRecipesFixture;
import std.test.Shards;

/** Structural sections, frames and linear guidance. */
class StructuralPartTests {
  public static function structural():Void {
    final tube = RectTube(40, 40, 3);
    check(tube.designation == "RECT-40x40x3", "rect tube designation");
    throws(() -> RectTube(10, 10, 6), "wall is too thick");
    final tubePart = tube.geometry(100);
    solid(tubePart, "rect tube");
    near(tubePart.volume(), (40 * 40 - 34 * 34) * 100, "rect tube volume");
    tubePart.close();

    final round = RoundTube(20, 2);
    check(round.designation == "ROUND-20x2", "round tube designation");
    throws(() -> RoundTube(10, 6), "wall is too thick");
    final roundPart = round.geometry(50);
    solid(roundPart, "round tube");
    near(roundPart.volume(), Math.PI * (10 * 10 - 8 * 8) * 50, "round tube volume");
    roundPart.close();

    final angle = Angle(30, 30, 3);
    check(angle.designation == "ANGLE-30x30x3", "angle designation");
    throws(() -> Angle(10, 10, 10), "thickness must be less than either leg");
    final anglePart = angle.geometry(40);
    solid(anglePart, "angle");
    near(anglePart.volume(), 171 * 40, "angle volume");
    anglePart.close();

    final channel = Channel(40, 20, 3);
    check(channel.designation == "CHANNEL-40x20x3", "channel designation");
    throws(() -> Channel(10, 10, 6), "thickness is too thick for its height");
    throws(() -> Channel(40, 3, 3), "must be less than the flange width");
    final channelPart = channel.geometry(60);
    solid(channelPart, "channel");
    near(channelPart.volume(), 222 * 60, "channel volume");
    channelPart.close();

    final bar = FlatBar(50, 5);
    check(bar.designation == "FLAT-50x5", "flat bar designation");
    throws(() -> FlatBar(-1, 5), "positive width and thickness");
    final barPart = bar.geometry(200);
    solid(barPart, "flat bar");
    near(barPart.volume(), 50 * 5 * 200, "flat bar volume");
    barPart.close();

    final tslot = TSlotExtrusion(20);
    check(tslot.designation == "GENERIC-TSLOT-20x20", "generic t-slot designation");
    throws(() -> TSlotExtrusion(-1), "positive size");
    final tslotPart = tslot.geometry(100);
    solid(tslotPart, "t-slot extrusion");
    final tslotBox = bounds(tslotPart);
    near(tslotBox.maxX, 10, "t-slot outer boundary");
    near(tslotBox.minZ, 0, "t-slot start");
    near(tslotBox.maxZ, 100, "t-slot end");
    final tslotVolume = tslotPart.volume();
    check(tslotVolume < 20 * 20 * 100, "t-slot removes material for slots and bore");
    check(tslotVolume > 10 * 20 * 100, "t-slot keeps most of its cross-section");
    // Four slots (3 mm x 6 mm throat plus 2 mm x 7 mm head) and a 3 mm bore, cut end to end.
    near(tslotVolume, (20 * 20 - 4 * (3 * 6 + 2 * 7) - Math.PI * 1.5 * 1.5) * 100, "t-slot volume");
    tslotPart.close();
    check(FlatBar(12.7, 3.2).designation == "FLAT-12.7x3.2", "fractional flat bar designation");
    check(TSlotExtrusion(25.4).designation == "GENERIC-TSLOT-25.4x25.4", "fractional generic t-slot designation");
    final hfs = TSlotExtrusion.forProfile("HFS5-2020");
    check(hfs.designation == "HFS5-2020" && hfs.family == "MISUMI HFS5", "catalog t-slot designation");
    near(hfs.slotWidth, 6, "HFS5 slot opening");
    near(hfs.tWidth, 12, "HFS5 slot head width");
    near(hfs.boreDiameter, 4.2, "HFS5 centre bore");
    final hfsPart = hfs.geometry(100);
    solid(hfsPart, "catalog t-slot extrusion");
    near(bounds(hfsPart).maxX, 10, "catalog t-slot outer boundary");
    check(hfsPart.volume() < 20 * 20 * 100, "catalog t-slot removes slot material");
    hfsPart.close();
    final hfs2040 = TSlotExtrusion.forProfile("HFS5-2040");
    check(hfs2040.height == 40, "catalog rectangular t-slot height");
    final hfs2040Part = hfs2040.geometry(50);
    solid(hfs2040Part, "catalog rectangular t-slot extrusion");
    check(hfs2040Part.volume() < 20 * 40 * 50, "catalog rectangular t-slot removes material");
    hfs2040Part.close();
    throws(() -> TSlotExtrusion.forProfile("HFS5-3030"), 'Unknown T-slot profile "HFS5-3030"');

    final frame = FrameAssembly();
    frame.point("A", 0, 0, 0);
    frame.point("B", 0, 0, 500);
    frame.point("C", 300, 0, 500);
    throws(() -> frame.point("A", 1, 1, 1), 'Duplicate frame point "A"');
    frame.point("D", 300, 0, 0);
    frame.member("upright", "A", "B", tube);
    frame.member("beam", "B", "C", tube);
    frame.member("brace", "C", "D", tslot);
    throws(() -> frame.member("upright", "A", "C", tube), 'Duplicate frame member "upright"');
    throws(() -> frame.member("bad", "A", "Z", tube), 'Unknown frame point "Z"');
    throws(() -> frame.member("bad", "A", "A", tube), 'needs distinct endpoints');
    throws(() -> frame.length("missing"), 'Unknown frame member "missing"');

    final zeroFrame = FrameAssembly();
    zeroFrame.point("A", 0, 0, 0);
    zeroFrame.point("D", 0, 0, 0);
    zeroFrame.member("zero", "A", "D", tube);
    throws(() -> zeroFrame.geometry("zero"), 'has coincident endpoints');

    near(frame.length("upright"), 500, "upright length");
    near(frame.length("beam"), 300, "beam length");
    final upright = frame.geometry("upright");
    solid(upright, "upright member");
    near(upright.volume(), (40 * 40 - 34 * 34) * 500, "upright member volume");
    final uprightBox = bounds(upright);
    near(uprightBox.maxX, 20, "upright cross-section extent");
    near(uprightBox.minZ, 0, "upright start");
    near(uprightBox.maxZ, 500, "upright end");
    upright.close();
    final beam = frame.geometry("beam");
    solid(beam, "beam member");
    final beamBox = bounds(beam);
    near(beamBox.minX, 0, "beam start");
    near(beamBox.maxX, 300, "beam end");
    near(beamBox.minZ, 480, "beam cross-section low");
    near(beamBox.maxZ, 520, "beam cross-section high");
    beam.close();

    // Section orientation: the channel's local +Y (its 40 mm height) follows the reference;
    // local +X (the 20 mm flanges) is reference x member axis.
    final channelFrame = FrameAssembly();
    channelFrame.point("P", 0, 0, 0);
    channelFrame.point("Q", 100, 0, 0);
    channelFrame.member("up", "P", "Q", channel);
    channelFrame.member("side", "P", "Q", channel, Vector(0, 1, 0));
    channelFrame.member("parallel", "P", "Q", channel, Vector(2, 0, 0));
    throws(() -> channelFrame.member("zeroRef", "P", "Q", channel, Vector(0, 0, 0)), "reference has zero length");
    final upChannel = channelFrame.geometry("up");
    final upBox = bounds(upChannel);
    near(upBox.minX, 0, "channel member start");
    near(upBox.maxX, 100, "channel member end");
    near(upBox.minZ, 0, "channel height starts on the member axis");
    near(upBox.maxZ, 40, "channel height follows the default +Z reference");
    upChannel.close();
    final sideChannel = channelFrame.geometry("side");
    final sideBox = bounds(sideChannel);
    // Reference +Y: local X = Y x X = -Z, so the flanges hang below the member axis.
    near(sideBox.minZ, -20, "channel flanges follow reference x axis");
    near(sideBox.maxZ, 0, "channel web on the member axis");
    sideChannel.close();
    throws(() -> channelFrame.geometry("parallel"), "reference is parallel to its axis");

    final cutList = frame.cutList();
    check(cutList.length == 2, "cut list groups by profile");
    for (line in cutList) {
      if (line.designation == tube.designation) {
        check(line.quantity == 2, "rect tube cut list quantity");
        near(line.totalLength, 800, "rect tube cut list total length");
      } else if (line.designation == tslot.designation) {
        check(line.quantity == 1, "t-slot cut list quantity");
        near(line.totalLength, 500, "t-slot cut list total length");
      } else {
        throw 'unexpected cut list designation "${line.designation}"';
      }
    }

    final detailedFrame = FrameAssembly();
    detailedFrame.point("A", 0, 0, 0);
    detailedFrame.point("B", 0, 0, 100);
    detailedFrame.member("detailed", "A", "B", tube, null, Mitre(10));
    near(detailedFrame.length("detailed"), 100, "detailed frame centreline length");
    near(detailedFrame.cutLength("detailed"), 105, "mitred stock length reaches the long point");
    final detailedPart = detailedFrame.geometry("detailed");
    solid(detailedPart, "detailed frame member");
    final detailedBox = bounds(detailedPart);
    near(detailedBox.minZ, -5, "mitre long point extends through the start node");
    near(detailedBox.maxZ, 100, "square frame end remains at its node");
    near(detailedPart.volume(), (40 * 40 - 34 * 34) * 100, "node-centred mitre preserves full stock volume");
    detailedPart.close();
    near(detailedFrame.cutList()[0].totalLength, 105, "mitre cut list includes its long point");
    throws(() -> detailedFrame.member("badSetback", "A", "B", tube, null, Mitre(0), null),
      "end-cut setback must be positive");

    final mitreCorner = FrameAssembly();
    final mitreTube = RectTube(20, 20, 2);
    mitreCorner.point("A", -100, 0, 0);
    mitreCorner.point("N", 0, 0, 0);
    mitreCorner.point("B", 0, 100, 0);
    mitreCorner.member("horizontal", "A", "N", mitreTube, null, null, Mitre(20));
    mitreCorner.member("vertical", "N", "B", mitreTube, null, Mitre(20));
    near(mitreCorner.cutLength("horizontal"), 110, "horizontal mitre cut length to long point");
    near(mitreCorner.cutLength("vertical"), 110, "vertical mitre cut length to long point");
    final horizontalMiter = mitreCorner.geometry("horizontal");
    final verticalMiter = mitreCorner.geometry("vertical");
    final analyticCornerVolume = 2 * (20 * 20 - 16 * 16) * 100;
    near(horizontalMiter.volume() + verticalMiter.volume(),
      analyticCornerVolume,
      "two 20 mm mitred tubes preserve analytic stock volume");
    checkOverlap(horizontalMiter, verticalMiter, 0, "L-corner mitres meet without overlap");
    final miterH = mitreCorner.geometry("horizontal");
    final miterV = mitreCorner.geometry("vertical");
    final miterUnion = materia.cad.modeling.Part.fuseAll([miterH, miterV]);
    miterH.close();
    miterV.close();
    near(miterUnion.volume(), analyticCornerVolume, "mitred L-corner union matches analytic stock volume");
    miterUnion.close();
    near(mitreCorner.cutList()[0].totalLength, 220, "mitred corner cut list uses long points");

    final copeFrame = FrameAssembly();
    final copeTube = RoundTube(20, 2);
    copeFrame.point("left", -50, 0, 0);
    copeFrame.point("node", 0, 0, 0);
    copeFrame.point("right", 50, 0, 0);
    copeFrame.point("branch", 0, 50, 0);
    copeFrame.member("mateLeft", "left", "node", copeTube);
    copeFrame.member("mateRight", "node", "right", copeTube);
    copeFrame.member("coped", "node", "branch", copeTube, null, Cope(10));
    near(copeFrame.cutLength("coped"), 50, "cope keeps node-to-node stock length");
    final copedPart = copeFrame.geometry("coped");
    final matePart = copeFrame.geometry("mateLeft");
    check(copedPart.volume() < (Math.PI * (10 * 10 - 8 * 8) * 50), "cope removes stock at the mating axis");
    checkOverlap(matePart, copedPart, 0, "cope cutter axis follows the mating member at the node");
  }

  public static function linearAxis():Void {
    final axis = LinearAxis();
    MachineAssemblyDescriptionTests.roundTrip(axis, "linear axis");
    check(axis.motor.designation == "23HS22-2804S", "linear axis motor designation");
    check(axis.bearing.designation == "6000-2Z", "linear axis default bearing matches the 10 mm screw");
    check(axis.coupling.designation == "COUPLING-6.35x10-18x30", "linear axis coupling joins motor and screw");
    near(axis.carriage.boreDiameter, 10, "linear axis carriage bore");
    check(axis.nut.lead == 2, "linear axis lead nut");
    check(axis.nut.thread.designation == "TR-D10-P2-S1-RH", "axis default thread is explicit");
    check(axis.screw.thread.designation == axis.nut.thread.designation,
      "axis screw and nut share thread specification");
    check(axis.guideBearingA.designation == "LM8UU", "linear axis round guide bearing");
    check(axis.guideSystem.bearingDesignation == "LM8UU", "linear axis guide catalog row");
    check(axis.guideSystem.rodFit == BearingShaftFit.Slip, "linear axis guide rod fit");
    check(axis.guideSystem.housingFit == BearingHousingFit.Slip, "linear axis guide seat fit");
    check(axis.guideSpacing
      >= axis.flangeBearingA.housing.face / 2 + axis.guideBearingA.boreDiameter / 2 + LinearAxis.RAIL_GAP,
      "linear axis guide rods clear the flange housing width");
    near(axis.guideSystem.rodDiameter, 7.99, "linear axis guide rod fit diameter");
    near(axis.guideSystem.seatDiameter, 15.0375, "linear axis guide seat fit diameter");
    near(axis.carriage.guideSeatDiameter, axis.guideSystem.seatDiameter, "carriage uses guide seat fit");
    near(axis.guideSystem.rodLength, axis.length, "guide rods span the axis");
    check(axis.guideRodA == axis.guideSystem.rodA && axis.guideBearingA == axis.guideSystem.bearingA,
      "axis exposes guide system components");
    final carriagePreview = axis.carriage.geometry();
    solid(carriagePreview, "carriage with nut and guide seats");
    check(carriagePreview.volume() < axis.carriage.width * axis.carriage.width * axis.carriage.length,
      "carriage preview cuts mounting and guide holes");
    carriagePreview.close();
    // Layout from the screw input: coupling half (15) + gap (2) + housing (depth), margin (20),
    // carriage (60) + stroke (200), margin (20), housing (depth) flush with the screw end.
    final depth = axis.flangeBearingA.housing.depth;
    near(depth, 14, "6000 housing depth");
    near(axis.bearingAPosition, 15 + 2 + depth / 2, "flange bearing A just past the coupling");
    near(axis.travelMin, 15 + 2 + depth + 30 + 30, "carriage travel starts a margin past flange bearing A");
    near(axis.travelMax - axis.travelMin, 200, "carriage travel equals the stroke");
    near(axis.bearingBPosition, axis.travelMax + 30 + 30 + depth / 2, "flange bearing B a margin past the travel end");
    near(axis.length, 365, "linear axis screw length");
    near(axis.screw.totalLength, axis.length, "linear axis screw total length");
    throws(() -> LinearAxis(23, 10, -1), "positive stroke");
    throws(() -> LinearAxis(23, 10, 200, "6001"), "bore does not match the screw diameter");
    throws(() -> LinearAxis(23, 66), "No catalog deep groove bearing has a 66 mm bore");
    throws(() -> LinearAxis(23, 10, 200, null, 2), "must clear the flange housing screw heads and lead nut");
    throws(() -> LinearAxis(23, 8), "explicit thread for a nondefault screw diameter");
    throws(() -> LinearAxis(23, 8, 200, null, 30, LeadScrewThread(MetricTrapezoidal, 10, 2)),
      "thread diameter must match the screw diameter");

    for (entry in axis.components()) {
      final part = entry.component.geometry(Envelope);
      check(part.valid(), '${entry.id} envelope is invalid');
      part.close();
    }
    final rail = axis.frame.geometry("rail");
    solid(rail, "linear axis rail");
    final railBox = rail.shape.bounds();
    near(railBox.get_min().get_z(), 21, "rail starts at the screw input");
    near(railBox.get_max().get_z(), 21 + axis.length, "rail ends at the screw end");
    // Beside the screw, clear of the housings (and their screw heads) and the carriage.
    final housing = axis.flangeBearingA.housing;
    check(railBox.get_max().get_y() <= -housing.face / 2 - 1, "rail clears the flange housings");
    check(railBox.get_max().get_y() <= -(housing.boltSpacing + axis.flangeBearingA.screw.spec.headDiameter) / 2 - 1,
      "rail clears the flange housing screw heads");
    check(railBox.get_max().get_y() <= -axis.carriage.width / 2 - 1, "rail clears the carriage");
    rail.close();
    final cutList = axis.frame.cutList();
    check(cutList.length == 1, "linear axis frame cut list");
    near(cutList[0].totalLength, axis.length, "linear axis rail length");

    final model = axis.assembly();
    final definition = model.definition("linear-axis");
    check(definition.joints.length == 16, "linear axis joint count");
    for (joint in definition.joints) {
      if (joint.id == "carriage-slide") {
        check(joint.limits.lower != null && joint.limits.lower == axis.travelMin, "carriage lower limit");
        check(joint.limits.upper != null && joint.limits.upper == axis.travelMax, "carriage upper limit");
      }
    }
    final state = model.initialState("linear-axis");
    near(state.worldConnector("coupling", "axis").z, 21, "coupling centred on the motor shaft tip");
    near(state.worldConnector("screw", "input").z, 21, "screw seats on the motor shaft");
    near(state.worldConnector("carriage", "bore").z, 21 + axis.travelMin, "carriage starts at its lower travel limit");
    near(state.worldConnector("guideBearingA", "axis").z,
      state.worldConnector("carriage", "bore").z,
      "first guide bearing is aligned at the lower stroke end");
    near(state.worldConnector("guideBearingB", "axis").z,
      state.worldConnector("carriage", "bore").z,
      "second guide bearing is aligned at the lower stroke end");
    near(state.worldConnector("guideRodA", "input").x, -axis.guideSpacing, "first guide rod offset");
    near(state.worldConnector("guideBearingA", "axis").x, -axis.guideSpacing, "first bearing follows guide rod");
    near(state.worldConnector("leadNut", "mountFace").z,
      state.worldConnector("carriage", "nutMount").z,
      "lead nut mounts to the carriage face");
    near(state.worldConnector("flangeA-bearing",
      "axis").z, 21 + axis.bearingAPosition, "flange bearing A on the screw");
    near(state.worldConnector("flangeB-bearing",
      "axis").z, 21 + axis.bearingBPosition, "flange bearing B on the screw");
    near(state.worldConnector("flangeA-bearing", "axis").z, 45, "flange bearing A position");
    near(state.worldConnector("flangeB-bearing", "axis").z, 379, "flange bearing B position");
    // Housing A mounts toward the motor, housing B is turned over to mount toward the far end:
    // both screw heads face the carriage and their tips point outboard.
    near(state.worldConnector("flangeA-screw1", "head").z,
      21 + axis.bearingAPosition + depth / 2,
      "flange A screw heads inboard");
    check(state.worldConnector("flangeA-screw1", "tip").z < 21 + axis.bearingAPosition - depth / 2,
      "flange A screw tips outboard");
    near(state.worldConnector("flangeB-screw1", "head").z,
      21 + axis.bearingBPosition - depth / 2,
      "flange B screw heads inboard");
    check(state.worldConnector("flangeB-screw1", "tip").z > 21 + axis.length, "flange B screw tips outboard");
    final prefixedModel = AssemblyModel();
    axis.addTo(prefixedModel, "axis-x");
    final prefixedState = prefixedModel.initialState("prefixed-linear-axis");
    check(axis.connector("carriageBore", "axis-x").instanceId == "axis-x/carriage",
      "linear axis exposes a prefix-aware carriage connector");
    check(prefixedModel.definition("prefixed-linear-axis").joints.any(joint -> joint.id == "axis-x/carriage-slide"),
      "linear axis prefixes its joints");
    axis.setTravel(prefixedState, 5, "axis-x");
    near(prefixedState.worldConnector("axis-x/carriage", "bore").z,
      21 + axis.travelMin + 5,
      "linear axis setTravel accepts the same instance prefix");

    axis.setTravel(state, 100);
    near(state.joint("coupling"), axis.nut.rotationFor(100), "screw rotation follows nut lead");
    near(state.worldConnector("carriage", "bore").z, 21 + axis.travelMin + 100, "carriage travels with screw rotation");
    near(state.worldConnector("guideBearingB", "axis").x, axis.guideSpacing, "bearing stays on second guide");
    final housingPart = axis.flangeBearingA.housing.geometry(Envelope);
    final guideRodPart = placedAt(axis.guideRodA.geometry(Envelope), state.worldPose("guideRodA"));
    checkOverlap(housingPart, guideRodPart, 0, "guide rod clears the flange housing");
    axis.setTravel(state, 0);
    final unturned = state.worldPose("carriage");
    axis.setTravel(state, 2);
    near(state.joint("coupling"), -2 * Math.PI, "right-hand screw turns negative about +Z to advance the nut along +Z");
    near(state.worldPose("carriage").qz, unturned.qz, "carriage does not rotate with screw");
    throws(() -> axis.setTravel(state, axis.stroke + 1), "outside its stroke");
    final multiAxis = LinearAxis(23, 10, 200, null, 30, LeadScrewThread(MetricTrapezoidal, 10, 2, 4));
    final multiState = multiAxis.assembly().initialState("linear-axis");
    multiAxis.setTravel(multiState, 8);
    near(multiState.joint("coupling"),
      -2 * Math.PI,
      "right-hand multi-start axis rotates negative to move 8 mm along +Z");
    near(multiState.worldConnector("carriage", "bore").z, 21 + multiAxis.travelMin + 8, "multi-start carriage travel");
    final leftAxis = LinearAxis(23, 10, 200, null, 30, LeadScrewThread(MetricTrapezoidal, 10, 2, 4, LeftHand));
    final leftState = leftAxis.assembly().initialState("linear-axis");
    leftAxis.setTravel(leftState, 8);
    near(leftState.joint("coupling"), 2 * Math.PI, "left-hand axis rotates positive about +Z to advance along +Z");
    state.setJoint("carriage-slide", axis.travelMax);
    near(state.joint("coupling"),
      axis.nut.rotationFor(axis.stroke),
      "assembly coupling drives screw rotation from carriage travel");
    throws(() -> state.setJoint("coupling", 0), "driven by coupled joint");
    state.forwardKinematics();
    near(state.worldConnector("guideBearingA", "axis").z,
      state.worldConnector("carriage", "bore").z,
      "first guide bearing is aligned at the upper stroke end");
    near(state.worldConnector("guideBearingB", "axis").z,
      state.worldConnector("carriage", "bore").z,
      "second guide bearing is aligned at the upper stroke end");
    final carriageEnd = state.worldConnector("carriage", "bore").z + axis.carriage.length / 2;
    near(state.worldConnector("flangeB-bearing", "axis").z - depth / 2 - carriageEnd,
      30,
      "carriage stops a margin short of flange bearing B");

    final bom = axis.bom();
    final lines = bom.lines();
    check(lines.length == 11, "linear axis BOM line count");
    check(bom.quantity(axis.bearing.designation) == 2, "linear axis bearing quantity");
    check(bom.quantity(axis.coupling.designation) == 1, "linear axis coupling in the BOM");
    check(bom.quantity(axis.nut.bom.partNumber) == 1, "linear axis lead nut in the BOM");
    check(bom.quantity(axis.screw.bom.partNumber) == 1, "thread-specific lead screw in the BOM");
    check(bom.quantity(axis.guideRodA.designation) == 2, "linear axis guide rods in the BOM");
    check(bom.quantity(axis.guideBearingA.designation) == 2, "linear axis guide bearings in the BOM");
    check(bom.quantity("RECT-20x15x2-L365") == 1, "linear axis rail in the BOM");
    check(bom.quantity(axis.flangeBearingA.screw.designation) == 8, "linear axis flange assembly screws");

    final railAxis = LinearAxis.forRailProfile("MGN12C");
    final railGuide = railAxis.railGuide ?? throw "profile rail axis selects a rail guide";
    near(railGuide.railLength, 254.7, "profile rail axis cut length");
    near(railGuide.stroke, railAxis.stroke, "profile rail axis stroke");
    near(railAxis.railGuideOffset, railAxis.travelMin - railGuide.travelMin, "profile rail axis guide offset");
    check(railAxis.carriage.hasRailMount, "profile rail axis carriage mount");
    final railCarriagePart = railAxis.carriage.geometry();
    solid(railCarriagePart, "profile rail axis carriage");
    railCarriagePart.close();
    final railModel = railAxis.assembly();
    final railDefinition = railModel.definition("linear-rail-axis");
    check(railDefinition.joints.length == 16, "profile rail axis joint count");
    final railState = railModel.initialState("linear-rail-axis");
    near(railState.worldConnector("profileBlock1", "rail").z,
      21 + railAxis.travelMin,
      "profile block follows carriage at lower travel");
    near(railState.worldConnector("profileRail", "axis").z + railGuide.travelMin,
      21 + railAxis.travelMin,
      "profile rail lower limit aligns with axis");
    check(railState.closureResiduals().length == 1, "profile rail closure recorded");
    near(railState.closureResiduals()[0].position, 0, "profile rail closure has no transverse error");
    final frameRail = railAxis.frame.geometry("rail");
    final profileRail = placedAt(railGuide.rail.geometry(Envelope), railState.worldPose("profileRail"));
    checkOverlap(frameRail, profileRail, 0, "frame rail clears the profile rail envelope");
    final frameRail2 = railAxis.frame.geometry("rail");
    final profileBlock = placedAt(railGuide.blocks[0].geometry(Envelope), railState.worldPose("profileBlock1"));
    checkOverlap(frameRail2, profileBlock, 0, "frame rail clears the profile block envelope");
    railAxis.setTravel(railState, railAxis.stroke);
    near(railState.worldConnector("profileBlock1", "rail").z,
      21 + railAxis.travelMax,
      "profile block follows carriage at upper travel");
    near(railState.worldConnector("profileRail", "axis").z + railGuide.travelMax,
      21 + railAxis.travelMax,
      "profile rail upper limit aligns with axis");
    final railBom = railAxis.bom();
    check(railBom.quantity(railGuide.rail.bom.partNumber) == 1, "profile rail axis rail in BOM");
    check(railBom.quantity(railGuide.blocks[0].bom.partNumber) == 1, "profile rail axis block in BOM");
    throws(() -> LinearAxis.forRailProfile("MGN99C"), 'Unknown linear rail profile "MGN99C"');
  }

  public static function pickingFrames():Void {
    final config = PickingStationConfigFixture.defaults();
    final rack = StorageRackFixture(config);
    final frame = rack.frame;
    MachineAssemblyDescriptionTests.roundTrip(rack, "storage rack", false, PickingStationRecipesFixture.registry());
    final clearWidth = config.rackWidth - 2 * frame.profile.size;
    final clearDepth = config.rackDepth - 2 * frame.profile.size;
    for (cut in frame.memberCuts()) {
      if (cut.name.indexOf("front-rail-") == 0 || cut.name.indexOf("back-rail-") == 0) {
        near(cut.length,
          clearWidth,
          cut.name + " is trimmed to the post faces");
      }
      else if (cut.name.indexOf("left-rail-") == 0 || cut.name.indexOf("right-rail-") == 0) {
        near(cut.length,
          clearDepth,
          cut.name + " is trimmed to the post faces");
      }
    }
    var feet = 0;
    for (entry in rack.instances()) {
      if (entry.id.indexOf("rack-01/feet/") == 0) {
        feet++;
        near(Math.abs(entry.pose.x),
          config.rackWidth / 2 - frame.profile.size / 2,
          "adjustable foot aligns with its post in X");
        near(Math.abs(entry.pose.y),
          config.rackDepth / 2 - frame.profile.size / 2,
          "adjustable foot aligns with its post in Y");
      }
    }
    check(feet == 4, "rack has one foot aligned to each post");
    check(rack.instances("rack-02")[0].id == "rack-02/frame", "storage rack instance listing accepts a caller prefix");
    final secondRackPosition = rack.positions("rack-02")[0];
    check(secondRackPosition.id == "rack-02/shelf-01/bin-01"
      && secondRackPosition.indicatorId == "rack-02/shelf-01/bin-01/indicator",
      "storage rack positions and indicators accept the caller prefix");
    final rackModel = AssemblyModel();
    rack.addTo(rackModel, "rack-02");
    final rackOccurrences = rackModel.definition("storage-rack").occurrences;
    check(rackOccurrences.any(occurrence -> occurrence.id == "rack-02/frame")
      && rackOccurrences.any(occurrence -> occurrence.id == "rack-02/shelf-01/bin-01/indicator"),
      "storage rack adds all occurrences below the caller prefix");
    check(rack.billOfMaterials().quantity("ISO4762-M5x12") == config.shelfCount * 4,
      "storage rack BOM includes shelf fasteners");
    checkOverlap(frame.memberGeometry("front-rail-0"),
      frame.memberGeometry("front-left"),
      0,
      "rack front rail terminates at the post face");
    checkOverlap(frame.memberGeometry("front-rail-0"),
      frame.memberGeometry("front-right"),
      0,
      "rack front rail clears the opposite post");
    checkOverlap(frame.memberGeometry("back-rail-0"),
      frame.memberGeometry("back-right"),
      0,
      "rack back rail terminates at the post face");
    checkOverlap(frame.memberGeometry("left-rail-0"),
      frame.memberGeometry("front-left"),
      0,
      "rack side rail terminates at the post face");
  }

  public static function linearRailGuide():Void {
    final guide = LinearGuideSystem.forRailProfile("MGN12C", 300);
    check(guide.spec.family == "HIWIN", "profile rail family");
    check(guide.spec.designation == "MGN12C", "profile rail designation");
    check(guide.blockCount == 1, "profile rail default block count");
    near(guide.spec.railWidth, 12, "MGN12 rail width");
    near(guide.spec.railHeight, 8, "MGN12 rail height");
    near(guide.spec.blockWidth, 27, "MGN12 block width");
    near(guide.spec.blockLength, 34.7, "MGN12 block length");
    near(guide.spec.blockHoleSpacingAcross, 20, "MGN12 block hole spacing across");
    near(guide.spec.blockHoleSpacingAlong, 15, "MGN12 block hole spacing along");
    near(guide.travelMin, 27.35, "profile rail lower travel");
    near(guide.travelMax, 272.65, "profile rail upper travel");
    near(guide.stroke, 245.3, "profile rail stroke");
    check(guide.rail.holePositions.length == 12, "profile rail mounting-hole count");
    near(guide.rail.holePositions[0], 10, "profile rail first mounting hole");
    near(guide.rail.holePositions[guide.rail.holePositions.length - 1], 285, "profile rail last mounting hole");
    near(guide.rail.connector("mount1").frame.z, 10, "profile rail mount connector");
    near(guide.blocks[0].connector("mount1").frame.z,
      -7.5,
      "profile block first mount connector (C = 15 along the rail)");

    final railPart = guide.rail.geometry(Envelope);
    solid(railPart, "profile rail envelope");
    final railBounds = bounds(railPart);
    final railBottom = railPart.shape.bounds().get_min().get_y();
    near(railBounds.minX, -6, "profile rail minimum x");
    near(railBounds.maxX, 6, "profile rail maximum x");
    near(railBounds.minZ, 0, "profile rail start");
    near(railBounds.maxZ, 300, "profile rail end");
    railPart.close();
    final blockPart = guide.blocks[0].geometry(Preview);
    solid(blockPart, "profile block envelope");
    final blockBounds = bounds(blockPart);
    final blockBounds3D = blockPart.shape.bounds();
    near(blockBounds.minX, -13.5, "profile block minimum x");
    near(blockBounds.maxX, 13.5, "profile block maximum x");
    near(blockBounds.minZ, -17.35, "profile block minimum z");
    near(blockBounds.maxZ, 17.35, "profile block maximum z");
    near(blockBounds3D.get_min().get_y(), 0, "profile block sits on the rail top");
    near(blockBounds3D.get_max().get_y(), 5, "profile block top above rail top");
    near(blockBounds3D.get_max().get_y() - railBottom, 13, "profile block height measured from rail bottom");
    blockPart.close();
    check(guide.blocks[0].connectors().length == 7, "profile block has four mount connectors, two axes and its top");
    check(guide.blocks[0].connector("top") != null, "profile block names its top");
    near(guide.blocks[0].connector("mount1").frame.x, -10, "profile block first mount X (across the rail)");
    near(guide.blocks[0].connector("mount1").frame.z, -7.5, "profile block first mount Z (along the rail)");
    near(guide.blocks[0].connector("mount2").frame.x, -10, "profile block second mount X (across the rail)");
    near(guide.blocks[0].connector("mount2").frame.z, 7.5, "profile block second mount Z (along the rail)");
    near(guide.blocks[0].connector("mount3").frame.x, 10, "profile block third mount X (across the rail)");
    near(guide.blocks[0].connector("mount3").frame.z, -7.5, "profile block third mount Z (along the rail)");
    near(guide.blocks[0].connector("mount4").frame.x, 10, "profile block fourth mount X (across the rail)");
    near(guide.blocks[0].connector("mount4").frame.z, 7.5, "profile block fourth mount Z (along the rail)");

    final model = guide.assembly();
    final definition = model.definition("linear-rail");
    check(definition.joints.length == 1, "profile rail joint count");
    final state = model.initialState("linear-rail");
    near(state.worldConnector("block1", "rail").z, guide.travelMin, "profile block starts at lower travel");
    near(state.worldConnector("block1", "mount1").z,
      guide.travelMin - guide.spec.blockHoleSpacingAlong / 2,
      "profile block mounting pattern at lower travel");
    guide.setTravel(state, guide.travelMax);
    near(state.worldConnector("block1", "rail").z, guide.travelMax, "profile block reaches upper travel");
    guide.setTravel(state, guide.travelMin);
    throws(() -> guide.setTravel(state, guide.travelMax + 1), "outside its limits");
    throws(() -> LinearGuideSystem.forRailProfile("MGN12C", 50), "leave room for a block");
    throws(() -> LinearGuideSystem.forRailProfile("MGN12C", 300, 20), "too short");
    throws(() -> LinearGuideSystem.forRailProfile("MGN12C", 300, 0), "at least one block");
    throws(() -> LinearGuideSystem.forRailProfile("MGN99C", 300), 'Unknown linear rail profile "MGN99C"');

    final bom = guide.bom();
    check(bom.quantity(guide.rail.bom.partNumber) == 1, "profile rail in BOM");
    check(bom.quantity(guide.blocks[0].bom.partNumber) == 1, "profile block in BOM");
    check(guide.components().length == 2, "profile rail component list");
  }
}

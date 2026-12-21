import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.Transmission;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import machinekit.motion.BallScrew;
import machinekit.motion.BallNut;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.LinearScale;
import machinekit.motion.MotorDriver;
import machinekit.motion.PowerSupply;
import machinekit.motion.ServoMotor;
import machinekit.motion.ScrewSupportUnit;
import machinekit.hydraulic.HydraulicCylinder;
import machinekit.pressbrake.GaugeFinger;
import machinekit.hydraulic.HydraulicSupply;
import machinekit.hydraulic.HydraulicValve;
import machinekit.fluid.FluidManifold;
import machinekit.fluid.CylinderPhaseSpeeds;
import machinekit.pressbrake.PressBrakeProfile;
import machinekit.pressbrake.ToolClamp;
import machinekit.pressbrake.ToolLayout;
import machinekit.pressbrake.ToolRow;
import machinekit.pressbrake.ToolSegment;
import machinekit.pressbrake.ToolStation;
import machinekit.pressbrake.ToolingCatalogue;
import machinekit.pressbrake.planning.PressGeometrySource;
import machinekit.pressbrake.planning.PressGeometryDatums;
import machinekit.pressbrake.planning.PressToolDatum;
import machinekit.pressbrake.planning.PressEnvelope;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.AssemblyDefinition.AssemblyVector;

/** An assumed fabricated block. Its lower face is z=0 and its section is centred. */
class PressBlock extends MachineComponent {
	public final width:Float;
	public final depth:Float;
	public final height:Float;
	public function new(name:String, width:Float, depth:Float, height:Float) {
		for (value in [width, depth, height]) if (!Math.isFinite(value) || value <= 0) throw "Invalid press block dimensions";
		super('$name-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}', name, "steel", true);
		this.width = width; this.depth = depth; this.height = height;
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part return Solids.named(Part.box(width, depth, height), "body");
}

/** X beam and the two uprights carrying the lift rails. */
class PressGaugeCarriage extends PressBlock {
	final boxes:Array<{name:String, bounds:Array<Float>}> = [];
	public function new() {
		super("Backgauge carriage", 800, 80, 60);
		box("beam", 800, 80, 60, 0, 0, 0);
		box("lift-drive-web", 20, 20, 10, 390, -20, -10);
		box("lift-drive-tray", 90, 10, 10, 445, -25, -10);
		box("lift-drive-post", 60, 20, 387.5, 450, -20, 0);
		for (end in 0...2) box(end == 0 ? "lift-near-pad" : "lift-far-pad", 60, 5, end == 0 ? 25 : 20,
			450, -7.5, end == 0 ? 2.5 : 367.5);
		for (side in [-1, 1]) box(side < 0 ? "left-upright" : "right-upright", 40, 40, 210, side * 200, 20, 60);
		addFacet(machinekit.component.CollisionHullFacet.fromBoxes([for (box in boxes) box.bounds]));
		addConnector("liftMotorPlate", Mount, atFrame(450, -20, -5));
		for (end in 0...2) addConnector(end == 0 ? "liftNearSupport" : "liftFarSupport", Mount,
			AssemblyFrames.compose(atFrame(450, 20, end == 0 ? 15 : 377.5), ScrewSupportUnit.bk12().connector("mount").frame));
		var railRotation = machinekit.assembly.AxisBuilder.orient(0, 0, 0, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
		var liftRotation:AssemblyFrame = {x: 0, y: 0, z: 0, qx: 0, qy: 0, qz: 1, qw: 0};
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			addConnector('block$name', Mount, AssemblyFrames.compose(atFrame(side * 200, 0, 0), railRotation));
			addConnector('liftRail$name', Mount, AssemblyFrames.compose(atFrame(side * 200, 0, 70), liftRotation));
		}
		addConnector("nutBracket", Mount, AssemblyFrames.compose(atFrame(0, 40, -25), railRotation));
	}
	function box(name:String, width:Float, depth:Float, height:Float, x:Float, y:Float, z:Float):Void
		boxes.push({name: name, bounds: [x - width / 2, y - depth / 2, z, x + width / 2, y + depth / 2, z + height]});
	static function atFrame(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.building([], parts -> {
			for (box in boxes) {
				var b = box.bounds;
				parts.push(Solids.named(Part.box(b[3] - b[0], b[4] - b[1], b[5] - b[2])
					.translated(new Vector((b[0] + b[3]) / 2, (b[1] + b[4]) / 2, b[2])), box.name));
			}
			return Solids.union(parts);
		});
}

/** Reservoir with the mounting seats of this reference hydraulic power unit. */
class PressHydraulicSupply extends HydraulicSupply {
	public function new(pressure:Float) {
		super(pressure);
		addConnector("valve", Mount, Solids.axial(0, 0, 200));
		addConnector("pump", Mount, Solids.axial(0, 60, 200));
		addConnector("motor", Mount, Solids.axial(60, 60, 200));
	}
	override public function componentType():Null<machinekit.component.ComponentType> return null;
}

/** Valve-block cover has two distribution-block seats. */
class PressHydraulicValve extends HydraulicValve {
	public function new() {
		super();
		addConnector("distributionA", Mount, Solids.axial(-30, 0, 60));
		addConnector("distributionB", Mount, Solids.axial(30, 0, 60));
	}
	override public function componentType():Null<machinekit.component.ComponentType> return null;
}

/** Reference light-curtain receiver envelope and its clear-field signal. No safety rating is inferred. */
class PressLightCurtain extends MachineComponent {
	public function new() {
		super("PRESS-LIGHT-CURTAIN", "Assumed light curtain interface", "aluminium 6061", true);
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
		addPort({name: "clear", kind: Signal, role: Supply, iface: Plug("generic", 3), required: false});
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part return Solids.named(Part.box(30, 30, 600), "receiver");
}

/** Reference 40 t torsion-bar press. X is along the bed, Y toward the backgauge, Z upward.
 * Joint Y1/Y2 values are downward ram travel; backgauge X is distance behind the punch line.
 */
class PressBrake extends MachineAssembly implements PressGeometrySource {
	public static inline final OPEN_TOOL_GAP_MM:Float = 80;
	public static inline final STROKE_MM:Float = 100;
	/** Reference flow setup: 80 mm tool gap, 1.5 mm stock and 10 mm approach clearance. */
	public static function referencePhaseSpeeds():CylinderPhaseSpeeds
		return new CylinderPhaseSpeeds(STROKE_MM, 80, 8, 70, OPEN_TOOL_GAP_MM - 1.5 - 10);
	/** Assumed hard-cap deflection allowance at maximum no-load flow speed, in millimetres. */
	public static inline var RAM_STOP_DEFLECTION_MM:Float = 0.05;

	/** Impact energy per unit mass gives stop stiffness per mass v²/d², hence tau = d/v. */
	public function ramStopResponse():materia.assembly.AssemblyJointStop
		return {timeConstantSec: RAM_STOP_DEFLECTION_MM / phaseSpeeds.maximumSpeed(), dampingRatio: 1};

	public final profile:PressBrakeProfile = StopControlled;
	public final bedLength:Float = 1600;
	public final bedHeight:Float = 800;
	public final openHeight:Float = 320;
	public final stroke:Float = STROKE_MM;
	public final throat:Float = 230;
	public final capacityN:Float = 40 * 1000 * 9.80665;
	public final gaugeWidth:Float = 800;
	public final fingerHalfSpacing:Float;
	public final gaugeTravel:Float = 500;
	public final gaugeRTravel:Float = 120;
	public final toolLayout:ToolLayout;
	public final cylinder:HydraulicCylinder;
	public final phaseSpeeds:CylinderPhaseSpeeds;
	public final supplyPressurePa:Float;
	public final withR:Bool;
	public final gaugeBaseHeight:Float;
	final poses:Map<String, AssemblyFrame> = [];
	final toolDatums:Array<PressToolDatum> = [];

	public function pressAssembly():MachineAssembly return this;
	public function pressProfile():PressBrakeProfile return profile;
	public function pressCapacityN():Float return capacityN;
	public function pressToolLayout():ToolLayout return toolLayout;
	public function pressGeometryDatums():PressGeometryDatums return {
		bed: "bed", ram: "ram", throat: "bed", fingers: ["fingerLeft", "fingerRight"],
		ramJoint: "Y1", depthJoint: "depth", gaugeXJoint: "X", gaugeRJoint: withR ? "R" : null,
		topSwitch: "ram-top", fingerSwitches: ["fingerLeft-contact", "fingerRight-contact"], tools: [for (tool in toolDatums) {station: tool.station, punch: tool.punch, die: tool.die, punches: tool.punches.copy(), dies: tool.dies.copy()}]
	};

	public function new(withR:Bool = true, ?layout:ToolLayout, ?phases:CylinderPhaseSpeeds, fingerHalfSpacing:Float = 300, installedTooling:Bool = true, gaugeDownTravel:Float = 0) {
		super();
		this.withR = withR;
		if (!Math.isFinite(fingerHalfSpacing) || fingerHalfSpacing <= GaugeFinger.WIDTH_MM / 2
			|| fingerHalfSpacing > (gaugeWidth - GaugeFinger.WIDTH_MM) / 2)
			throw "Manual finger spacing must separate both fingers and keep them on the backgauge carrier";
		this.fingerHalfSpacing = fingerHalfSpacing;
		cylinder = new HydraulicCylinder(160, 100, STROKE_MM);
		phaseSpeeds = phases == null ? referencePhaseSpeeds() : phases;
		if (Math.abs(phaseSpeeds.stroke - STROKE_MM) > 1e-6) throw "Press flow setup must match the ram stroke";
		supplyPressurePa = capacityN / (2 * cylinder.pistonArea());
		var punch = ToolingCatalogue.straight(), die = ToolingCatalogue.dies()[1];
		var punchRow = new ToolRow([new ToolSegment(Punch(punch), 100), new ToolSegment(Punch(punch), 50)], [0]);
		var dieRow = new ToolRow([new ToolSegment(SingleV(die), 200)], []);
		toolLayout = layout == null ? new ToolLayout(bedLength, [new ToolStation("V12", punchRow, dieRow, (bedLength - 200) / 2)]) : layout;
		if (toolLayout.bedLength != bedLength || toolLayout.stations().length == 0) throw "Reference press needs installed tooling on its 1600 mm bed";
		var minimumDie = Math.POSITIVE_INFINITY;
		for (station in toolLayout.stations()) minimumDie = Math.min(minimumDie, machinekit.pressbrake.ToolProfiles.height(station.dies.profile));
		// Additional physical downward rail travel registers a formed lip below the die-top datum.
		if (!Math.isFinite(gaugeDownTravel) || gaugeDownTravel < 0 || gaugeDownTravel > minimumDie)
			throw "Downward gauge travel must keep the finger contact at or above the bed";
		gaugeBaseHeight = bedHeight + minimumDie;
		var frame = new PressFrame();
		place("bed", frame, at(0, 0, 0));
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right", joint = side < 0 ? "Y1" : "Y2";
			mounted('cylinder$name', side < 0 ? cylinder : new HydraulicCylinder(160, 100, STROKE_MM),
				"mount", "bed", 'cylinder$name');
			var rod = cylinder.movingRod();
			place('rod$name', rod, AssemblyFrames.compose(pose('cylinder$name'), at(0, 0, cylinder.bodyLength + cylinder.stemLength)));
			addMateOnAxis(joint, "prismatic", 'cylinder$name', "extension", 'rod$name', "mount",
				{x: 0, y: 1, z: 0}, 0, {lower: 0, upper: stroke, velocity: null, effort: null, overtravel: 1});
			setJointStop(joint, ramStopResponse());
			mounted('scale$name', new LinearScale(stroke + 40, 1000), "mount", "bed", 'scale$name');
			addEncoder('ram$name', joint, 'scale$name');
		}
		addCoupling("torsion-bar", "Y1", "Y2", 1);
		var supply = new PressHydraulicSupply(supplyPressurePa);
		mounted("hydraulicSupply", supply, "mount", "bed", "hydraulicSupply");
		mounted("hydraulicPump", new PressBlock("Assumed hydraulic pump envelope", 60, 60, 60), "mount", "hydraulicSupply", "pump");
		mounted("hydraulicMotor", new PressBlock("Assumed hydraulic pump motor envelope", 60, 60, 60), "mount", "hydraulicSupply", "motor");
		var valve = new PressHydraulicValve();
		mounted("ramValve", valve, "mount", "hydraulicSupply", "valve");
		var hose:machinekit.component.BomItem = {partNumber: "ASSUMED-HYDRAULIC-G1/2-HOSE",
			description: "Assumed G1/2 hydraulic hose assembly", quantity: 1, material: null};
		connectPorts("hydraulic-feed", "hydraulicSupply", "P", "ramValve", "P", hose);
		connectPorts("hydraulic-return", "ramValve", "T", "hydraulicSupply", "T", hose);
		for (chamber in ["A", "B"]) {
			mounted('ramDistribution$chamber', new FluidManifold(Hydraulic, 2), "mount", "ramValve", 'distribution$chamber');
			connectPorts('ramDistribution$chamber-feed', "ramValve", chamber, 'ramDistribution$chamber', "input", hose);
		}
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			var outlet = side < 0 ? "out1" : "out2";
			connectPorts('ram$name-A', "ramDistributionA", outlet, 'cylinder$name', "A", hose);
			connectPorts('ram$name-B', "ramDistributionB", outlet, 'cylinder$name', "B", hose);
			addCylinder('hydraulic$name', side < 0 ? "Y1" : "Y2", 'cylinder$name', "ramValve", phaseSpeeds);
		}
		// Assumed 0.1 mm switch windows and release hysteresis; coordinates are measured ram travel.
		addSwitch("ram-top", "Y1", {lower: -0.1, upper: 0.1, velocity: null, effort: null}, 0.1);
		addSwitch("ram-speed-change", "Y1", {lower: phaseSpeeds.changePoint, upper: stroke,
			velocity: null, effort: null}, 0.1);
		addSwitch("ram-bottom", "Y1", {lower: stroke - 0.1, upper: stroke + 0.1,
			velocity: null, effort: null}, 0.1);
		var ram = new PressBlock("Ram beam", bedLength - 50, 50, 220);
		ram.addConnector("cylinderLeft", Mount, AssemblyFrames.compose(at(-650, 0, 220),
			AssemblyFrames.compose({x: 0, y: 0, z: 0, qx: 1, qy: 0, qz: 0, qw: 0}, Solids.axial(0, 0, 0))));
		mounted("ram", ram, "cylinderLeft", "rodLeft", "mount");
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			var guide = new PressBlock("Ram guide", 40, 25, 200);
			guide.addConnector("rear", Mount, at(0, 12.5, 0));
			guide.addConnector("front", Mount, at(0, -12.5, 0));
			ram.addConnector('guide$name', Mount, at(side * 755, -25, 30));
			mounted('guide$name', guide, "rear", "ram", 'guide$name');
			var bracket = new PressBlock('Ram torsion bracket $name', 40, 25, 200);
			bracket.addConnector("rear", Mount, at(0, 12.5, 0));
			bracket.addConnector("bar", Mount, at(-side * 20, 0, 180));
			mounted('ramBracket$name', bracket, "rear", 'guide$name', "front");
		}
		// Both rods travel together; their ram seats remain coincident throughout the stroke.
		addMemberConnector("ram", "tool-mount", at(0, 0, 0));
		var bar = new PressBlock("Torsion bar", 1470, 20, 20);
		bar.addConnector("left", Mount, at(-735, 0, 0));
		mounted("torsionBar", bar, "left", "ramBracketLeft", "bar");
		if (installedTooling) installTools();
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			var support = new PressBlock("Front sheet support", 80, 300, 20);
			support.addConnector("rear", Mount, at(0, 150, 0));
			mounted('support$name', support, "rear", "bed", 'support$name');
			mounted('curtain$name', new PressLightCurtain(), "mount", "bed", 'curtain$name');
		}
		// Assumed 48 V bus covers simultaneous peak servo demand and a 1.5 kW braking shunt.
		mounted("cabinet", new PressCabinet(), "mount", "bed", "cabinet");
		mounted("power", new PowerSupply(ServoMotor.LOW_VOLTAGE_BUS, new machinekit.power.DcCurrent(30), 3, 120, 60, 30, 1500),
			"mount", "cabinet", "power");
		// The depth stop slides on a real rail hung from the upper crossmember.
		mounted("depthRail", LinearRail.metric("MGN12C", 300), "base", "bed", "depthRail");
		addMemberConnector("depthRail", "block-start", Solids.axial(0, 0, 140));
		place("depthBlock", LinearRailBlock.metric("MGN12C"), AssemblyFrames.compose(pose("depthRail"), at(0, 0, 140)));
		addMateOnAxis("depth", "prismatic", "depthRail", "block-start", "depthBlock", "rail",
			{x: 0, y: -1, z: 0}, 0, {lower: 0, upper: stroke, velocity: null, effort: null, overtravel: 1});
		var stop = new PressBlock("Mechanical depth stop", 100, 80, 40);
		stop.addConnector("block", Mount, {x: 0, y: 40, z: 20, qx: 0, qy: 0, qz: 1, qw: 0});
		stop.addConnector("nutBracket", Mount, at(90, 0, 40));
		mounted("depthStop", stop, "block", "depthBlock", "top");
		servoScrew("depth", "depthStop", "depth", new BallScrew(300), at(730, 447, 940),
			{x: 0, y: 0, z: -1}, {x: 0, y: 0, z: 1}, "GENERIC-LV-SERVO-50W", 1);
		var carriage = new PressGaugeCarriage();
		var gaugeRail = LinearRail.metric("MGN12C", 650);
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			mounted('gaugeRail$name', gaugeRail, "base", "bed", 'gaugeRail$name');
		}
		var block = LinearRailBlock.metric("MGN12C");
		if (80 + gaugeTravel + block.spec.blockLength / 2 > gaugeRail.length)
			throw "Backgauge block must stay on its physical rail through full X travel";
		addMemberConnector("gaugeRailLeft", "block-start", Solids.axial(0, 0, 80));
		place("gaugeBlockLeft", block, AssemblyFrames.compose(pose("gaugeRailLeft"), at(0, 0, 80)));
		addMateOnAxis("X", "prismatic", "gaugeRailLeft", "block-start", "gaugeBlockLeft", "rail",
			{x: 0, y: 1, z: 0}, 0, {lower: 0, upper: gaugeTravel, velocity: null, effort: null, overtravel: 1});
		mounted("gaugeX", carriage, "blockLeft", "gaugeBlockLeft", "top");
		mounted("gaugeBlockRight", LinearRailBlock.metric("MGN12C"), "top", "gaugeX", "blockRight");
		var alongY = machinekit.assembly.AxisBuilder.orient(0, 180, 635, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);

		servoScrew("X", "gaugeX", "gaugeX", new BallScrew(650), alongY,
			{x: 0, y: 1, z: 0}, {x: 0, y: 1, z: 0}, "GENERIC-LV-SERVO-200W", 2);
		var gaugeParent = withR ? "gaugeR" : "gaugeFixed";
		var lift = new PressGaugeLift(fingerHalfSpacing);
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			mounted('gaugeRRail$name', LinearRail.metric("MGN12C", 300), "base", "gaugeX", 'liftRail$name');
		}
		addMemberConnector("gaugeRRailLeft", "lift-start", Solids.axial(0, 0, gaugeBaseHeight - 750));
		var liftBlock = LinearRailBlock.metric("MGN12C");
		if (withR) {
			place("gaugeRBlockLeft", liftBlock, AssemblyFrames.compose(pose("gaugeRRailLeft"), at(0, 0, gaugeBaseHeight - 750)));
			addMateOnAxis("R", "prismatic", "gaugeRRailLeft", "lift-start", "gaugeRBlockLeft", "rail",
				{x: 0, y: 1, z: 0}, 0, {lower: -gaugeDownTravel, upper: gaugeRTravel, velocity: null, effort: null, overtravel: 1});
		} else {
			place("gaugeRBlockLeft", liftBlock, AssemblyFrames.compose(pose("gaugeRRailLeft"), at(0, 0, gaugeBaseHeight - 750)));
			addMate("manual-lift-height", "fixed", "gaugeRRailLeft", "lift-start", "gaugeRBlockLeft", "rail");
		}
		mounted(gaugeParent, lift, "blockLeft", "gaugeRBlockLeft", "top");
		mounted("gaugeRBlockRight", LinearRailBlock.metric("MGN12C"), "top", gaugeParent, "blockRight");
		if (withR) servoScrew("R", gaugeParent, "gaugeR", new BallScrew(400), at(450, 270, 650),
			{x: 0, y: 0, z: 1}, {x: 0, y: 0, z: 1}, "GENERIC-LV-SERVO-100W", 3);
		for (side in [-1, 1]) {
			var id = side < 0 ? "fingerLeft" : "fingerRight";
			place(id, new GaugeFinger(), at(side * fingerHalfSpacing, 0, gaugeBaseHeight));

			var joint = '$id-hinge';
			addMateOnAxis(joint, "revolute", gaugeParent, side < 0 ? "fingerLeft" : "fingerRight", id, "mount",
				{x: -1, y: 0, z: 0}, 0,
				{lower: -GaugeFinger.DROP_ANGLE, upper: 0, velocity: null, effort: null,
					overtravel: GaugeFinger.OVERTRAVEL});
			setPassive(joint);
			setJointStop(joint, GaugeFinger.stopResponse());
			addSwitch('$id-contact', joint, GaugeFinger.contactWindow(), GaugeFinger.SWITCH_HYSTERESIS);
			bindSwitchSource('$id-contact', id, "contact");
		}
	}

	function installTools():Void {
		for (station in toolLayout.stations()) {
			var firstDie:Null<String> = null, firstPunch:Null<String> = null;
			var dies:Array<String> = [], punches:Array<String> = [];
			for (placement in station.dies.placements(station.offset - bedLength / 2)) {
				var id = '${station.id}-die-${Dimension.format(placement.start)}';
				dies.push(id); if (firstDie == null) firstDie = id;
				var mountX = placement.segment.connector("mount").frame.x;
				addMemberConnector("bed", '$id-seat', Solids.axial(placement.start + mountX, 0, bedHeight));
				mounted(id, placement.segment, "mount", "bed", '$id-seat');
			}
			for (placement in station.punches.placements(station.offset - bedLength / 2)) {
				var id = '${station.id}-punch-${Dimension.format(placement.start)}';
				punches.push(id); if (firstPunch == null) firstPunch = id;
				var punchHeight = machinekit.pressbrake.ToolProfiles.height(placement.segment.profile);
				var dieHeight = machinekit.pressbrake.ToolProfiles.height(station.dies.profile);
				var holderHeight = openHeight - punchHeight - dieHeight - OPEN_TOOL_GAP_MM;
				if (holderHeight <= 0) throw "Tool stack leaves no space for the upper clamp";
				var mountX = placement.segment.connector("mount").frame.x;
				addMemberConnector("ram", '$id-seat', Solids.axial(placement.start + mountX, 0, 0));
				mounted('$id-clamp', new ToolClamp(Manual, placement.segment.length, 40, holderHeight), "mount", "ram", '$id-seat');
				mounted(id, placement.segment, "mount", '$id-clamp', "tool");
			}
			if (firstPunch == null || firstDie == null) throw 'Station "${station.id}" has no physical contact members';
			toolDatums.push({station: station.id, punch: firstPunch, die: firstDie, punches: punches, dies: dies});
		}
	}

	function servoScrew(joint:String, carriage:String, id:String, screw:BallScrew, screwPose:AssemblyFrame,
			axis:AssemblyVector, along:AssemblyVector, motorName:String, outlet:Int):Void {
		var motor = ServoMotor.model(motorName);

		var supportParent = joint == "R" ? "gaugeX" : "bed";
		mounted('$id-motorPlate', new PressMotorPlate(), "base", supportParent,
			joint == "X" ? "gaugeMotorPlate" : joint == "R" ? "liftMotorPlate" : "depthMotorPlate");
		mounted('$id-motor', motor, "mountFace", '$id-motorPlate', "motor");
		place('$id-screw', screw, screwPose);
		addMateOnAxis('$id-turn', "continuous", '$id-motor', "shaftAxis", '$id-screw', "input", {x: 0, y: 1, z: 0});

		var nut = new BallNut();
		mounted('$id-nutBracket', new PressNutBracket(nut, joint == "X" ? 100 : joint == "R" ? 200 : 140, joint == "X" ? 100 : 60), "mount", carriage, "nutBracket");
		mounted('$id-nut', nut, "mountFace", '$id-nutBracket', "nut");

		var near = ScrewSupportUnit.bk12(), far = ScrewSupportUnit.bf12();
		var nearPosition = BallScrew.INPUT_JOURNAL_LENGTH / 2;
		var farPosition = screw.totalLength - BallScrew.JOURNAL_LENGTH / 2;
		mounted('$id-supportNear', near, "mount", supportParent,
			joint == "X" ? "gaugeNearSupport" : joint == "R" ? "liftNearSupport" : "depthNearSupport");
		mounted('$id-supportFar', far, "mount", supportParent,
			joint == "X" ? "gaugeFarSupport" : joint == "R" ? "liftFarSupport" : "depthFarSupport");

		var sense = machinekit.assembly.Sense.SenseTools.fromAlignment(axis.x * along.x + axis.y * along.y + axis.z * along.z);
		addTransmission('$id-lead', joint, '$id-turn', Transmission.LeadScrew('$id-screw', '$id-nut'), sense);
		supportScrew('$id-lead', near.support, far.support, farPosition - nearPosition);
		mounted('$id-driver', new MotorDriver("GENERIC-LV-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(32)),
			"mount", "cabinet", 'driver$outlet');
		connectPorts('$id-power', "power", 'power$outlet', '$id-driver', "power");
		addMotor('$id-drive', '$id-turn', '$id-motor', '$id-driver');
	}

	static function at(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);
	function place(id:String, part:MachineComponent, pose:AssemblyFrame):Void {
		addComponent(id, part, pose); poses.set(id, pose);
	}
	/** Locate from connectors owned by the two parts, without adding pose-derived datums. */
	function mounted(id:String, part:MachineComponent, connector:String, parent:String, seat:String):Void {
		var parentFrame = memberConnectorFrame(parent, seat);
		var childFrame = part.connector(connector).frame;
		place(id, part, AssemblyFrames.compose(AssemblyFrames.compose(pose(parent), parentFrame), AssemblyFrames.inverse(childFrame)));
		addMate('$id-fixed', "fixed", parent, seat, id, connector);
	}

	function pose(id:String):AssemblyFrame {
		var result = poses.get(id);
		if (result == null) throw 'Press has no member "$id"';
		return result;
	}
}

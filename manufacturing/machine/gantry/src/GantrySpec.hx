package materia.machine.gantry;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.material.ValueBasis;

/** Mechanical drive choice: ratios are derived from these physical parts. */
enum GantryDrive {
  Screw(thread:LeadScrewThread);
  Belt(profile:TimingBeltProfile, teeth:Int, width:Float);
  Rack(moduleSize:Float, pinionTeeth:Int, width:Float);
  HelicalRack(normalModule:Float, pinionTeeth:Int, width:Float, helixAngle:Float);
}

/** Motor selection is explicit; a braked motor exposes its physical brake for commissioning. */
enum GantryMotor {
  Stepper(frame:Int);
  Servo(designation:String);
  BrakedServo(power:String);
}
enum GantryStructure {
  Aluminium;
  Steel(frame:materia.machine.structural.RectTube, beam:materia.machine.structural.RectTube);
}
/** Front-face four-block X carriage with fixed Z blocks and moving Z rails. */
typedef FrontGuideLayout = {
  var xRailSpacing:Float;
  var xBlockSpacing:Float;
  var zRailSpacing:Float;
  var zBlockSpacing:Float;
  var carriageThickness:Float;
  var movingThickness:Float;
  /** Raise the complete fixed-Z-block/moving-rail pattern relative to the beam. */
  @:optional var zGuideOffset:Float;
  @:optional var zRibDepth:Float;
  @:optional var zRibWidth:Float;
  @:optional var zRibWall:Float;
}

typedef GantryOptions = {
  @:optional var driveX:GantryDrive;
  @:optional var driveY:GantryDrive;
  @:optional var driveZ:GantryDrive;
  @:optional var dualY:Bool;
  @:optional var railProfile:String;
  @:optional var motorFrame:Int;
  @:optional var frameProfile:String;
  @:optional var beamProfile:String;
  @:optional var tableMounted:Bool;
  @:optional var head:GantryHead;
  @:optional var racking:Float;
  @:optional var supplyVoltage:materia.machine.control.power.DcVoltage;
  @:optional var microsteps:Int;
  @:optional var frontExtension:Float;
  @:optional var sideExtension:Float;
  @:optional var frameLift:Float;
  @:optional var toolReach:Float;
  @:optional var catalogueRackMount:Bool;
  @:optional var frontGuides:FrontGuideLayout;
  @:optional var beamFootThickness:Null<Float>;
  @:optional var beamFootWelded:Bool;
  @:optional var beamFootMaterial:String;
  @:optional var railProfileY:String;
  @:optional var yBlockSpacing:Null<Float>;
  @:optional var railPadHeight:Null<Float>;
  @:optional var motor:GantryMotor;
  @:optional var motorX:GantryMotor;
  @:optional var motorY:GantryMotor;
  @:optional var motorZ:GantryMotor;
  @:optional var reducer:materia.machine.motion.PlanetaryReducer;
  @:optional var reducerX:materia.machine.motion.PlanetaryReducer;
  @:optional var reducerY:materia.machine.motion.PlanetaryReducer;
  @:optional var reducerZ:materia.machine.motion.PlanetaryReducer;
  @:optional var preload:materia.machine.motion.transmission.PreloadedPinionMount;
  @:optional var structure:GantryStructure;
  @:optional var cableChain:materia.machine.motion.CableChain;
  @:optional var cableChainOffsetX:AssemblyVector;
  @:optional var cableChainOffsetY:AssemblyVector;
  @:optional var supplyCurrent:Null<materia.machine.control.power.DcCurrent>;
}

/** Optional rotary head; the translational assembly exposes the flange without one. */
enum GantryHead {
  None;
  C;
  CA;
}

/** Travel is in millimetres. Frame and guide dimensions describe parts, not virtual joints. */
class GantrySpec {
  public final catalogueRackMount:Bool;
  public final driveX:GantryDrive;
  public final driveY:GantryDrive;
  public final driveZ:GantryDrive;
  public final dualY:Bool;
  public final railProfile:String;
  public final motorFrame:Int;
  public final frameProfile:String;
  public final beamProfile:String;
  public final tableMounted:Bool;
  public final head:GantryHead;
  public final microsteps:Int;
  public final frontGuides:Null<FrontGuideLayout>;
  public final beamFootThickness:Float;
  public final beamFootWelded:Bool;
  public final beamFootMaterial:Null<String>;
  public final railProfileY:String;
  public final yBlockSpacing:Float;
  public final railPadHeight:Float;
  public final motor:GantryMotor;
  public final motorX:GantryMotor;
  public final motorY:GantryMotor;
  public final motorZ:GantryMotor;
  public final reducer:Null<materia.machine.motion.PlanetaryReducer>;
  public final reducerX:Null<materia.machine.motion.PlanetaryReducer>;
  public final reducerY:Null<materia.machine.motion.PlanetaryReducer>;
  public final reducerZ:Null<materia.machine.motion.PlanetaryReducer>;
  public final preload:Null<materia.machine.motion.transmission.PreloadedPinionMount>;
  public final structure:GantryStructure;
  public final cableChain:Null<materia.machine.motion.CableChain>;
  public final cableChainOffsetX:AssemblyVector;
  public final cableChainOffsetY:AssemblyVector;
  public final supplyCurrent:Null<materia.machine.control.power.DcCurrent>;
  /** Extra frame length ahead of Y travel, clearing an overhanging tool's vertical sweep. */
  public final frontExtension:Float;
  /** Extra space on each X side between the tool travel and the Y frame guides. */
  public final sideExtension:Float;
  /** Extra frame elevation above the default work envelope, in millimetres. */
  public final frameLift:Float;
  /** Requested forward flange reach, in millimetres; enlarged as needed to clear the Z column. */
  public final toolReach:Float;
  /** Allowed side-to-side displacement; a stated design assumption until measured. */
  public final racking:Float;
  public final rackingBasis:ValueBasis;
  public final supplyVoltage:materia.machine.control.power.DcVoltage;
  /** Provenance for the authored machine layout and electrical settings. */
  public final assumedFields:Array<String>;

  public function new(public final travelX:Float = 1500,
      public final travelY:Float = 1000,
      public final travelZ:Float = 500,
      ?options:GantryOptions) {
    final selected:GantryOptions = options ?? {};
    dualY = selected.dualY ?? true;
    railProfile = selected.railProfile ?? "MGN12C";
    motorFrame = selected.motorFrame ?? 23;
    frameProfile = selected.frameProfile ?? "HFS5-4040";
    beamProfile = selected.beamProfile ?? "HFS5-4040";
    tableMounted = selected.tableMounted ?? false;
    head = selected.head ?? None;
    final racking = selected.racking ?? 0.5;
    final supplyVoltage = selected.supplyVoltage;
    microsteps = selected.microsteps ?? 16;
    final frontExtension = selected.frontExtension ?? 0.0;
    final sideExtension = selected.sideExtension ?? 0.0;
    final frameLift = selected.frameLift ?? 0.0;
    final toolReach = selected.toolReach ?? 0.0;
    for (value in [travelX, travelY, travelZ, racking]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Gantry dimensions and electrical limits must be finite and positive";
      }
    }
    if (microsteps <= 0) throw "Gantry microsteps must be positive";
    if (!Math.isFinite(frontExtension)
      || frontExtension < 0) {
      throw "Gantry front extension must be finite and non-negative";
    }
    if (!Math.isFinite(sideExtension)
      || sideExtension < 0) {
      throw "Gantry side extension must be finite and non-negative";
    }
    if (!Math.isFinite(frameLift) || frameLift < 0) throw "Gantry frame lift must be finite and non-negative";
    beamFootThickness = selected.beamFootThickness ?? 12;
    beamFootMaterial = selected.beamFootMaterial;
    beamFootWelded = selected.beamFootWelded == true;
    if (beamFootWelded && beamFootMaterial != "steel") throw "Welded gantry feet require steel feet";
    if (!Math.isFinite(beamFootThickness) || beamFootThickness <= 0) throw "Invalid beam foot thickness";
    frontGuides = selected.frontGuides;
    if (frontGuides != null) {
      for (value in [
        frontGuides.xRailSpacing,
        frontGuides.xBlockSpacing,
        frontGuides.zRailSpacing,
        frontGuides.zBlockSpacing,
        frontGuides.carriageThickness,
        frontGuides.movingThickness
      ]) {
        if (!Math.isFinite(value) || value <= 0) throw "Front guide dimensions must be finite and positive";
      }
    }
    final zGuideOffset = frontGuides?.zGuideOffset;
    if (zGuideOffset != null && (!Math.isFinite(zGuideOffset)
      || zGuideOffset < 0)) {
      throw "Z guide offset must be finite and non-negative";
    }
    if (frontGuides != null && frontGuides.zRibDepth != null) {
      final ribs:Array<Null<Float>> = [frontGuides.zRibDepth, frontGuides.zRibWidth, frontGuides.zRibWall];
      for (v in ribs) {
        if (v == null
          || !Math.isFinite(v) || v <= 0) {
          throw "Z stiffeners require depth, width and wall";
        }
      }
    }
    railProfileY = selected.railProfileY ?? railProfile;
    yBlockSpacing = selected.yBlockSpacing ?? 0;
    railPadHeight = selected.railPadHeight ?? 0;
    if (!Math.isFinite(yBlockSpacing) || yBlockSpacing < 0
      || !Math.isFinite(railPadHeight) || railPadHeight < 0) {
      throw "Invalid Y guide mounting dimensions";
    }
    motor = selected.motor ?? Stepper(motorFrame);
    motorX = selected.motorX ?? motor;
    motorY = selected.motorY ?? motor;
    motorZ = selected.motorZ ?? motor;
    reducer = selected.reducer;
    reducerX = selected.reducerX ?? reducer;
    catalogueRackMount = selected.catalogueRackMount == true;
    reducerY = selected.reducerY ?? reducer;
    reducerZ = selected.reducerZ;
    preload = selected.preload;
    structure = selected.structure ?? Aluminium;
    cableChain = selected.cableChain;
    supplyCurrent = selected.supplyCurrent;
    cableChainOffsetX = selected.cableChainOffsetX ?? AssemblyVector(0.0, 0.0, 0.0);
    cableChainOffsetY = selected.cableChainOffsetY ?? AssemblyVector(0.0, 0.0, 0.0);
    for (offset in [cableChainOffsetX, cableChainOffsetY]) {
      for (value in [offset.x,
        offset.y, offset.z]) {
        if (!Math.isFinite(value)) throw "Cable-chain mounting offsets must be finite";
      }
    }
    if (supplyVoltage == null && (!isStepper(motorX)
      || !isStepper(motorY) || !isStepper(motorZ))) {
      throw "Servo gantries need an explicit DC bus voltage";
    }
    this.driveX = selected.driveX ?? Belt(TimingBeltProfile.GT2, 20, 9);
    this.driveY = selected.driveY ?? Belt(TimingBeltProfile.GT2, 20, 9);
    this.driveZ = selected.driveZ ?? Screw(LeadScrewThread(MetricTrapezoidal, 12, 3));
    this.frontExtension = frontExtension;
    this.sideExtension = sideExtension;
    this.frameLift = frameLift;
    if (!Math.isFinite(toolReach) || toolReach < 0) throw "Gantry tool reach must be finite and non-negative";
    this.toolReach = toolReach;
    this.racking = racking;
    rackingBasis = ValueBasis.Assumed;
    this.supplyVoltage = supplyVoltage ?? materia.machine.control.power.DcVoltage(24);
    assumedFields = [
      "travelX",
      "travelY",
      "travelZ",
      "driveX",
      "driveY",
      "driveZ",
      "dualY",
      "railProfile",
      "motorFrame",
      "frameProfile",
      "beamProfile",
      "tableMounted",
      "head",
      "racking",
      "supplyVoltage",
      "microsteps",
      "frontExtension",
      "sideExtension",
      "frameLift",
      "toolReach",
      "railProfileY",
      "yBlockSpacing",
      "railPadHeight",
      "motor",
      "motorX",
      "motorY",
      "motorZ",
      "reducer",
      "reducerX",
      "reducerY",
      "reducerZ",
      "preload",
      "structure",
      "cableChain",
      "cableChainOffsetX",
      "cableChainOffsetY",
      "supplyCurrent"
    ];
    for (axis in ["x", "y", "z"]) validateReduction(axis);
  }
  function validateReduction(axis:String):Void {
    if (reducerFor(axis) == null) return;
    final drive = if (axis == "x") driveX else if (axis == "y") driveY else driveZ;
    if (drive is Belt(_, _, _)) {
      throw "Reducer stage requires a screw or rack drive";
    }
    final choice = motorFor(axis);
    if (choice is BrakedServo(_)) {
      throw "A braked servo requires a direct shaft joint";
    }
  }
  public static function isStepper(choice:GantryMotor):Bool return switch choice {
    case Stepper(_):
      true;
    case _:
      false;
  };
  public function motorFor(axis:String):GantryMotor return if (axis == "z") motorZ else if (axis == "y") motorY
    else motorX;
  public function motorPart(axis:String):materia.machine.component.MachineComponent return switch motorFor(axis) {
    case Stepper(frame):
      materia.machine.motion.NemaStepper.frame(frame);
    case Servo(name):
      materia.machine.motion.AxisServoMotor(name);
    case BrakedServo(power):
      materia.machine.motion.BrakeServo(materia.machine.component.ComponentValues().setToken("power", power));
  };
  public function reducerFor(axis:String):Null<materia.machine.motion.PlanetaryReducer> return if (axis == "z") reducerZ
    else if (axis
    == "y") reducerY else reducerX;
  public function frameSection(beam:Bool = false):GantrySection return switch structure {
    case Aluminium:
      GantrySection(materia.machine.structural.TSlotExtrusion.forProfile(beam ? beamProfile : frameProfile));
    case Steel(frame, member):
      GantrySection(null, beam ? member : frame);
  };
  public function driveFootprint(axis:String, baseline:Float):Float {
    final stage = reducerFor(axis);
    if (isStepper(motorFor(axis)) && stage == null) return baseline;
    return Math.max(baseline,
      Math.max(materia.machine.motion.AxisMotor.of(motorPart(axis)).face + 12,
      stage == null ? 0 : stage.n("diameter") + 12));
  }

}

package materia.project;

import materia.project.SceneArtifactError;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactProcessTypes;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import std.bytes.Bytes;

typedef SceneArtifactFaceRange = SceneArtifactTypes.SceneArtifactFaceRange;
typedef SceneArtifactPart = SceneArtifactTypes.SceneArtifactPart;
typedef SceneArtifactData = SceneArtifactTypes.SceneArtifactData;
typedef SceneArtifactCellController = SceneArtifactTypes.SceneArtifactCellController;
typedef SceneArtifactSignalPort = SceneArtifactTypes.SceneArtifactSignalPort;
typedef SceneArtifactCellSignal = SceneArtifactTypes.SceneArtifactCellSignal;
typedef SceneArtifactHistory = SceneArtifactTypes.SceneArtifactHistory;
typedef SceneArtifactProject = SceneArtifactTypes.SceneArtifactProject;
typedef SceneArtifactMotionKey = SceneArtifactTypes.SceneArtifactMotionKey;
typedef SceneArtifactProjectMotion = SceneArtifactTypes.SceneArtifactProjectMotion;

typedef SceneArtifactMachineMotion = SceneArtifactMotionTypes.SceneArtifactMachineMotion;
typedef SceneArtifactPrintedPattern = SceneArtifactMotionTypes.SceneArtifactPrintedPattern;
typedef SceneArtifactMarkerPattern = SceneArtifactMotionTypes.SceneArtifactMarkerPattern;
typedef SceneArtifactBoardPattern = SceneArtifactMotionTypes.SceneArtifactBoardPattern;
typedef SceneArtifactEnclosureGuard = SceneArtifactMotionTypes.SceneArtifactEnclosureGuard;
typedef SceneArtifactHobbing = SceneArtifactMotionTypes.SceneArtifactHobbing;
typedef SceneArtifactHobbingHandling = SceneArtifactMotionTypes.SceneArtifactHobbingHandling;
typedef SceneArtifactPressBrakeStep = SceneArtifactMotionTypes.SceneArtifactPressBrakeStep;
typedef SceneArtifactPressExtraction = SceneArtifactMotionTypes.SceneArtifactPressExtraction;
typedef SceneArtifactPressBrake = SceneArtifactMotionTypes.SceneArtifactPressBrake;
typedef SceneArtifactCableChainVisual = SceneArtifactMotionTypes.SceneArtifactCableChainVisual;
typedef SceneArtifactChainEnd = SceneArtifactMotionTypes.SceneArtifactChainEnd;
typedef SceneArtifactBeltVisual = SceneArtifactMotionTypes.SceneArtifactBeltVisual;
typedef SceneArtifactBeltWrap = SceneArtifactMotionTypes.SceneArtifactBeltWrap;
typedef SceneArtifactAxisProgram = SceneArtifactMotionTypes.SceneArtifactAxisProgram;
typedef SceneArtifactHullContact = SceneArtifactMotionTypes.SceneArtifactHullContact;
typedef SceneArtifactDigitalProgram = SceneArtifactMotionTypes.SceneArtifactDigitalProgram;
typedef SceneArtifactDigitalEvent = SceneArtifactMotionTypes.SceneArtifactDigitalEvent;

typedef SceneArtifactRobotSensor = SceneArtifactToolTypes.SceneArtifactRobotSensor;
typedef SceneArtifactLaser = SceneArtifactToolTypes.SceneArtifactLaser;
typedef SceneArtifactLidarModel = SceneArtifactToolTypes.SceneArtifactLidarModel;
typedef SceneArtifactCameraModel = SceneArtifactToolTypes.SceneArtifactCameraModel;
typedef SceneArtifactRobotTool = SceneArtifactToolTypes.SceneArtifactRobotTool;
typedef SceneArtifactScrewdriverBit = SceneArtifactToolTypes.SceneArtifactScrewdriverBit;
typedef SceneArtifactScrewdriver = SceneArtifactToolTypes.SceneArtifactScrewdriver;
typedef SceneArtifactGripper = SceneArtifactToolTypes.SceneArtifactGripper;
typedef SceneArtifactTorch = SceneArtifactToolTypes.SceneArtifactTorch;
typedef SceneArtifactMobileBase = SceneArtifactToolTypes.SceneArtifactMobileBase;
typedef SceneArtifactMobileEnergy = SceneArtifactToolTypes.SceneArtifactMobileEnergy;
typedef SceneArtifactFloorPose = SceneArtifactToolTypes.SceneArtifactFloorPose;

typedef SceneArtifactPowerUpOffset = SceneArtifactMissionTypes.SceneArtifactPowerUpOffset;
typedef SceneArtifactPowerUpSideOffset = SceneArtifactMissionTypes.SceneArtifactPowerUpSideOffset;
typedef SceneArtifactMission = SceneArtifactMissionTypes.SceneArtifactMission;
typedef SceneArtifactToolChangerTool = SceneArtifactMissionTypes.SceneArtifactToolChangerTool;
typedef SceneArtifactToolChanger = SceneArtifactMissionTypes.SceneArtifactToolChanger;
typedef SceneArtifactScrewEngagement = SceneArtifactMissionTypes.SceneArtifactScrewEngagement;
typedef SceneArtifactScrewEntrySearch = SceneArtifactMissionTypes.SceneArtifactScrewEntrySearch;
typedef SceneArtifactArmConfiguration = SceneArtifactMissionTypes.SceneArtifactArmConfiguration;
typedef SceneArtifactMissionSignal = SceneArtifactMissionTypes.SceneArtifactMissionSignal;
typedef SceneArtifactMissionWait = SceneArtifactMissionTypes.SceneArtifactMissionWait;
typedef SceneArtifactMissionWaypoint = SceneArtifactMissionTypes.SceneArtifactMissionWaypoint;
typedef SceneArtifactMissionStep = SceneArtifactMissionTypes.SceneArtifactMissionStep;
typedef SceneArtifactLook = SceneArtifactMissionTypes.SceneArtifactLook;
typedef SceneArtifactLookSite = SceneArtifactMissionTypes.SceneArtifactLookSite;
typedef SceneArtifactGrasp = SceneArtifactMissionTypes.SceneArtifactGrasp;
typedef SceneArtifactJointTarget = SceneArtifactMissionTypes.SceneArtifactJointTarget;
typedef SceneArtifactWeld = SceneArtifactMissionTypes.SceneArtifactWeld;
typedef SceneArtifactWeldPass = SceneArtifactMissionTypes.SceneArtifactWeldPass;
typedef SceneArtifactWeldWeave = SceneArtifactMissionTypes.SceneArtifactWeldWeave;
typedef SceneArtifactWeldFace = SceneArtifactMissionTypes.SceneArtifactWeldFace;
typedef SceneArtifactWeldSegment = SceneArtifactMissionTypes.SceneArtifactWeldSegment;
typedef SceneArtifactTorchPose = SceneArtifactMissionTypes.SceneArtifactTorchPose;
typedef SceneArtifactWeldProcess = SceneArtifactMissionTypes.SceneArtifactWeldProcess;
typedef SceneArtifactPlace = SceneArtifactMissionTypes.SceneArtifactPlace;

typedef SceneArtifactMachiningMission = SceneArtifactProcessTypes.SceneArtifactMachiningMission;
typedef SceneArtifactMachiningSetupJoint = SceneArtifactProcessTypes.SceneArtifactMachiningSetupJoint;
typedef SceneArtifactWorkOffset = SceneArtifactProcessTypes.SceneArtifactWorkOffset;
typedef SceneArtifactMachiningTarget = SceneArtifactProcessTypes.SceneArtifactMachiningTarget;
typedef SceneArtifactMachining = SceneArtifactProcessTypes.SceneArtifactMachining;
typedef SceneArtifactController = SceneArtifactProcessTypes.SceneArtifactController;
typedef SceneArtifactTool = SceneArtifactProcessTypes.SceneArtifactTool;
typedef SceneArtifactPrintingHeader = SceneArtifactProcessTypes.SceneArtifactPrintingHeader;
typedef SceneArtifactPrinting = SceneArtifactProcessTypes.SceneArtifactPrinting;
typedef SceneArtifactShaper = SceneArtifactProcessTypes.SceneArtifactShaper;
typedef SceneArtifactHeater = SceneArtifactProcessTypes.SceneArtifactHeater;

/** Selects whether thread reaction comes from the qualified process model or a physical coupled screw joint. */
enum abstract SceneArtifactScrewEngagementMode(String) from String to String {
  var ProcessModel = "process_model";
  var PhysicalThread = "physical_thread";
}

/** Versioned, producer-independent scene geometry exchange format. */
class SceneArtifact {
  public static inline final VERSION:Int = 53;
  public static inline final MAX_BYTES:Int = 150000000;
  /**
   * Assembly definition and state records grow with the assembly, about 1.8 kB per occurrence (a 2000-part sheet router
   * is 3.6 MB): room for about 17 000 occurrences, well inside the whole artifact's limit.
   */
  public static inline final MAX_ASSEMBLY_BYTES:Int = 32000000;

  public static function encode(data:SceneArtifactData):Bytes
    return SceneArtifactCodec.encode(data);

  public static function digest(data:SceneArtifactData):String
    return SceneArtifactCodec.digest(data);

  public static function tryDecode(source:Bytes):Result<SceneArtifactData, SceneArtifactError>
    return SceneArtifactCodec.tryDecode(source);

  public static function tryDecodeView(source:Bytes):Result<SceneArtifactData, SceneArtifactError>
    return SceneArtifactCodec.tryDecodeView(source);

  public static function decode(source:Bytes):SceneArtifactData
    return SceneArtifactCodec.decode(source);

  public static function decodeView(source:Bytes):SceneArtifactData
    return SceneArtifactCodec.decodeView(source);

  public static function decodeProject(raw:Any):SceneArtifactProject
    return SceneArtifactCodec.decodeProject(raw);

  public static function toolController(data:SceneArtifactData, tool:SceneArtifactRobotTool):Null<String>
    return SceneArtifactValidator.toolController(data, tool);

  public static function assignToolControllers(data:SceneArtifactData):Void
    SceneArtifactValidator.assignToolControllers(data);

  /** Validates a decoded artifact part's mesh data and identifiers. */
  public static function validatePart(part:SceneArtifactPart, requireEdgeIds:Bool = false):Void
    SceneArtifactValidator.validatePart(part, requireEdgeIds);

  /** Validates a scene artifact's header, assembly, and mission metadata. */
  public static function validateHeader(data:SceneArtifactData):Void
    SceneArtifactValidator.validateHeader(data);

  static function encodeMission(mission:SceneArtifactMission):Bytes
    return SceneArtifactCodec.encodeMission(mission);

  static function decodeMission(bytes:Bytes):SceneArtifactMission
    return SceneArtifactCodec.decodeMission(bytes);

  static function validateScrewEntrySearch(search:Null<SceneArtifactScrewEntrySearch>,
      hasScrews:Bool,
      maximumApproachMeters:Float,
      data:SceneArtifactData,
      fail:(String) -> Void):Void
    SceneArtifactMissionValidator.validateScrewEntrySearch(search, hasScrews, maximumApproachMeters, data, fail);

  static function validateScrewEngagement(engagement:Null<SceneArtifactScrewEngagement>,
      hasScrews:Bool,
      fail:(String) -> Void):Void
    SceneArtifactMissionValidator.validateScrewEngagement(engagement, hasScrews, fail);
}

import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A rigid frame as reports write it (mm). */
typedef TendingFrameRecord = {
  var x:Float;
  var y:Float;
  var z:Float;
  var qx:Float;
  var qy:Float;
  var qz:Float;
  var qw:Float;
}

/** The DH gripper's measured frame: finger offset, flange and grasp centre in the vendor CAD's coordinates (mm). */
typedef TendingReferenceFrame = {
  var offset:Array<Float>;
  var flange:Array<Float>;
  var grasp:Array<Float>;
}

/** Hashes of the geometry a report was computed from. */
typedef TendingProvenance = {
  var toolSha256:String;
  var fixtureSha256:String;
  var armSha256:String;
  var placementSeedSha256:String;
}

/** One station/side/heading of a saved access report, as later stages read it. */
typedef TendingAccessRow = {
  var profile:String;
  var station:String;
  var side:String;
  var yawDegrees:Int;
  var ikStatus:String;
  var hits:Array<TendingElectricAccessSupport.AccessHit>;
  var q:Array<Float>;
  /** Absent in reports that predate route sampling. */
  var routeQ:Null<Array<Array<Float>>>;
  var path:Array<AssemblyFrame>;
  var wrist:AssemblyFrame;
  /** Arm samples of the end-stop search; clearance-first proposals only. */
  var locatingQ:Null<Array<Array<Float>>>;
}

/** The outcome of one transfer search. The optional counters depend on whether a saved proposal was reused. */
typedef TendingTransferPlan = {
  var found:Bool;
  var failure:String;
  var waypoints:Null<Array<Array<Float>>>;
  var iterations:Int;
  var nodes:Int;
  var edgeChecks:Int;
  var checkSeconds:Float;
  var totalSeconds:Float;
  var buildSeconds:Float;
  @:optional var reused:Bool;
  @:optional var qualifiedRigidPairs:Int;
  @:optional var proposalFailures:Array<String>;
  @:optional var continuousQueries:Int;
  @:optional var pointCacheHits:Int;
  @:optional var edgeCacheHits:Int;
}

typedef TendingWithdrawalPlan = {
  var stockOwner:String;
  var jawOpeningMm:Float;
  var viseJawMm:Int;
  var ordering:String;
  var freeEdgesClear:Bool;
  var guardedEdges:Array<Int>;
  var failedEdge:Int;
  var failure:Null<String>;
  var complete:Bool;
  var graspReleaseCertified:Bool;
}

typedef TendingRigidQualification = {
  var first:String;
  var second:String;
  var gapMm:Float;
  var requiredMm:Float;
}

/** One planned case as the planner report writes it. */
typedef TendingPlannedCase = {
  var station:String;
  var side:String;
  var operation:String;
  var activeStockOwner:String;
  var jawOpeningMm:Float;
  var jointTurnOffsetsRad:Array<Float>;
  var transfer:TendingTransferPlan;
  var approachStateTransferClear:Bool;
  var constrainedApproachClear:Bool;
  var contactPhaseStartSample:Int;
  var failedApproachEdge:Int;
  var approachFailure:Null<String>;
  var failedJawOpeningMm:Float;
  var requiresGuardedContact:Bool;
  var withdrawal:Null<TendingWithdrawalPlan>;
  var locating:Null<TendingContactSearchPolicy>;
  var rigidQualifications:Array<TendingRigidQualification>;
  var transportRigidQualifications:Array<TendingRigidQualification>;
  var approachCheckSeconds:Float;
  var plannerPositiveControl:Null<TendingTransferPlan>;
  var routeQ:Array<Array<Float>>;
  var complete:Bool;
}

/** The part of a `TendingPlannedCase` the cycle review reads back. */
typedef TendingPlannedRoute = {
  var station:String;
  var side:String;
  var activeStockOwner:String;
  var jawOpeningMm:Float;
  var jointTurnOffsetsRad:Array<Float>;
  var transfer:{found:Bool, waypoints:Null<Array<Array<Float>>>};
  var approachStateTransferClear:Bool;
  var constrainedApproachClear:Bool;
  var failedApproachEdge:Int;
  var requiresGuardedContact:Bool;
  var withdrawal:Null<{
    stockOwner:String,
    jawOpeningMm:Float,
    freeEdgesClear:Bool,
    guardedEdges:Array<Int>
  }>;
  var locating:Null<TendingContactSearchPolicy>;
}

typedef TendingJawStroke = {
  var clear:Bool;
  var failure:Null<String>;
  var strokeMmPerJaw:Int;
  var sweepObjects:Int;
  var stockSeparatingPlanes:Array<{member:String, separationMm:Float, method:String}>;
  var declaredContacts:Array<String>;
  var method:String;
  var scope:String;
}

typedef TendingDoorSweep = {
  var clear:Bool;
  var failure:Null<String>;
  var sweptPieces:Int;
  var strokeMm:Float;
  var park:Array<Float>;
  var method:String;
  var scope:String;
}

/**
 * A bounded search for contact along a checked corridor. Both searches share the limits; an end-stop search names one
 * `contact` and its clearance, a support search its `expectedContacts` and where on the final segment it starts.
 */
typedef TendingContactSearchPolicy = {
  @:optional var commandCorridorClear:Bool;
  @:optional var clearanceMm:Float;
  @:optional var contact:String;
  @:optional var restGapLimitMm:Float;
  @:optional var expectedContacts:Array<String>;
  @:optional var entryFraction:Float;
  @:optional var minimumPresearchClearanceMm:Float;
  @:optional var sampleTravelMm:Float;
  var returnCorridorClear:Bool;
  var returnPolicy:String;
  var commandTravelMm:Float;
  var forceLimitN:Float;
  var contactThresholdN:Float;
  var commandSpeedMmPerSecond:Float;
  var speedLimitMmPerSecond:Float;
  var totalPointSpeedLimitMmPerSecond:Float;
  var timeoutSeconds:Float;
  var numericalPenetrationLimitMm:Float;
  var stableSamples:Int;
  var simulationOnly:Bool;
  var hardwareQualified:Bool;
}

/** Limits of the slow, guarded separation of a registered part from the open vise. */
typedef TendingExtractionPolicy = {
  var clearanceXmm:Float;
  var maximumStepMm:Float;
  var slowSeparationDistanceMm:Float;
  var commandSpeedMmPerSecond:Float;
  var forceLimitN:Float;
  var speedLimitMmPerSecond:Float;
  var totalPointSpeedLimitMmPerSecond:Float;
  var timeoutSeconds:Float;
  var airRejoinClearanceMm:Float;
  var numericalPenetrationLimitMm:Float;
  var simulationOnly:Bool;
  var hardwareQualified:Bool;
}

typedef TendingRegistrationPolicy = {
  var maximumPointMotionMm:Float;
  var positionToleranceMm:Float;
  var orientationToleranceRad:Float;
  var extraction:Null<TendingExtractionPolicy>;
  var simulationOnly:Bool;
  var hardwareQualified:Bool;
}

/** What a released or clamped part must satisfy at rest. Null fields take the full-pose, loaded-support defaults. */
typedef TendingSeatingPolicy = {
  var supportContacts:Array<String>;
  var positionToleranceMm:Float;
  var datum:String;
  var requireSupportLoad:Null<Bool>;
  var orientationConstraint:Null<String>;
  var orientationToleranceRad:Float;
  var stableSamples:Int;
  var timeoutSeconds:Float;
  var minimumSupportForceN:Float;
  var simulationOnly:Bool;
}

/** Everything the review requires of one case's contact phases. */
typedef TendingGuardLimits = {
  var expectedContacts:Array<String>;
  var beforePickup:Null<TendingRegistrationPolicy>;
  var beforeRelease:Null<TendingContactSearchPolicy>;
  var afterRelease:TendingSeatingPolicy;
  var afterClamp:TendingSeatingPolicy;
  var approach:{maxTravelMm:Float, requireContactAtArrival:Null<Bool>, supportConfirmationAfterRelease:Bool};
  var withdrawal:{maxTravelMm:Float};
  var pathToleranceReserveMm:Float;
  var numericalPenetrationLimitMm:Float;
  var timeoutSeconds:Int;
  var forceLimitN:Null<Float>;
  var speedLimitMmPerSecond:Null<Float>;
  var hardwareQualified:Bool;
  var failureResponse:String;
}

/** One joint-space edge of a reviewed route. */
typedef TendingRouteEdge = {
  var kind:String;
  var from:Array<Float>;
  var to:Array<Float>;
  var contactPolicy:Null<TendingGuardLimits>;
  var separating:Bool;
  var stockOwner:String;
  var jawOpeningMm:Float;
}

typedef TendingLocatingCorridor = {
  var samples:Array<Array<Float>>;
  var limits:TendingContactSearchPolicy;
}

typedef TendingPlacingCorridor = {
  var limits:TendingContactSearchPolicy;
  var samples:Array<Array<Float>>;
  var incoming:Array<TendingRouteEdge>;
  var outgoing:Array<TendingRouteEdge>;
}

/** The executable form of one reviewed station/side case. */
typedef TendingRuntimeProfile = {
  var caseReference:String;
  var incoming:Array<TendingRouteEdge>;
  var outgoing:Array<TendingRouteEdge>;
  var jaw:{
    openPerJawMm:Int,
    graspPerJawMm:Int,
    requiresGraspConfirmationBeforeUnclamp:Bool,
    requiresSupportConfirmationAfterRelease:Bool
  };
  var seating:Null<TendingSeatingPolicy>;
  var locating:Null<TendingLocatingCorridor>;
  var placing:Null<TendingPlacingCorridor>;
  var registration:Null<TendingRegistrationPolicy>;
  var clamping:Null<TendingSeatingPolicy>;
  var doorPolicy:String;
  var park:Array<Float>;
  var simulationOnly:Bool;
  var ordinaryMissionCompatible:Bool;
  var stopPolicy:String;
}

/** A planned case with the evidence and policies the cycle review attached to it. */
typedef TendingReviewedCase = {
  var plan:TendingPlannedRoute;
  var jawStrokeClear:Bool;
  var guardLimits:TendingGuardLimits;
  var runtimeProfile:TendingRuntimeProfile;
}

typedef TendingReportSource = {
  var path:String;
  var sha256:String;
}

/** The part of a cycle review its runtime consumers read back. */
typedef TendingCycleReviewRecord = {
  var placementStrategy:Null<String>;
  var modelSimulationReady:Bool;
  var runtimeProfiles:Array<TendingRuntimeProfile>;
  var sources:Array<TendingReportSource>;
  var provenance:TendingProvenance;
  var park:Array<Float>;
}

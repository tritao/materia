import TendingElectricRecords;
import std.json.JsonField;
import std.json.JsonObject;

/** Decodes the electric study's saved JSON reports into the records its later stages share. */
class TendingElectricReports {
  public static function referenceFrame(text:String):TendingReferenceFrame {
    final root = TendingRecordReader.parse(text, "DH reference frame");
    return {offset: root.numbers("offset"), flange: root.numbers("flange"), grasp: root.numbers("grasp")};
  }

  public static function provenance(root:TendingRecordReader):TendingProvenance {
    final value = root.record("provenance");
    return {
      toolSha256: value.text("toolSha256"),
      fixtureSha256: value.text("fixtureSha256"),
      armSha256: value.text("armSha256"),
      placementSeedSha256: value.text("placementSeedSha256")
    };
  }

  /** The `results` of an access report, its partial progress file or a clearance proposal. */
  public static function accessRows(root:TendingRecordReader):Array<TendingAccessRow>
    return [for (row in root.records("results")) {
      profile: row.text("profile"),
      station: row.text("station"),
      side: row.text("side"),
      yawDegrees: row.integer("yawDegrees"),
      ikStatus: row.text("ikStatus"),
      hits: [for (hit in row.records("hits")) {
        first: hit.text("first"),
        second: hit.text("second"),
        distanceMm: hit.number("distanceMm")
      }],
      q: row.numbers("q"),
      routeQ: row.optionalSamples("routeQ"),
      path: row.frames("path"),
      wrist: row.frame("wrist"),
      locatingQ: row.optionalSamples("locatingQ")
    }];

  /** The `results` of a planner report. */
  public static function plannedRoutes(root:TendingRecordReader):Array<TendingPlannedRoute>
    return [for (row in root.records("results")) plannedRoute(row)];

  static function plannedRoute(row:TendingRecordReader):TendingPlannedRoute {
    final transfer = row.record("transfer");
    final withdrawal = row.optionalRecord("withdrawal");
    final locating = row.optionalRecord("locating");
    return {
      station: row.text("station"),
      side: row.text("side"),
      activeStockOwner: row.text("activeStockOwner"),
      jawOpeningMm: row.number("jawOpeningMm"),
      jointTurnOffsetsRad: row.numbers("jointTurnOffsetsRad"),
      transfer: {found: transfer.flag("found"), waypoints: transfer.optionalSamples("waypoints")},
      approachStateTransferClear: row.flag("approachStateTransferClear"),
      constrainedApproachClear: row.flag("constrainedApproachClear"),
      failedApproachEdge: row.integer("failedApproachEdge"),
      requiresGuardedContact: row.flag("requiresGuardedContact"),
      withdrawal: withdrawal == null ? null : {
        stockOwner: withdrawal.text("stockOwner"),
        jawOpeningMm: withdrawal.number("jawOpeningMm"),
        freeEdgesClear: withdrawal.flag("freeEdgesClear"),
        guardedEdges: withdrawal.integers("guardedEdges")
      },
      locating: locating == null ? null : contactSearch(locating)
    };
  }

  public static function cycleReview(root:TendingRecordReader):TendingCycleReviewRecord return {
    placementStrategy: root.optionalText("placementStrategy"),
    modelSimulationReady: root.flag("modelSimulationReady"),
    runtimeProfiles: [for (row in root.records("runtimeProfiles")) runtimeProfile(row)],
    sources: [for (row in root.records("sources")) {path: row.text("path"), sha256: row.text("sha256")}],
    provenance: provenance(root),
    park: root.numbers("park")
  };

  static function runtimeProfile(row:TendingRecordReader):TendingRuntimeProfile {
    final jaw = row.record("jaw");
    final seating = row.optionalRecord("seating");
    final locating = row.optionalRecord("locating");
    final placing = row.optionalRecord("placing");
    final registered = row.optionalRecord("registration");
    final clamping = row.optionalRecord("clamping");
    return {
      caseReference: row.text("caseReference"),
      incoming: routeEdges(row, "incoming"),
      outgoing: routeEdges(row, "outgoing"),
      jaw: {
        openPerJawMm: jaw.integer("openPerJawMm"),
        graspPerJawMm: jaw.integer("graspPerJawMm"),
        requiresGraspConfirmationBeforeUnclamp: jaw.flag("requiresGraspConfirmationBeforeUnclamp"),
        requiresSupportConfirmationAfterRelease: jaw.flag("requiresSupportConfirmationAfterRelease")
      },
      seating: seating == null ? null : seatingPolicy(seating),
      locating: locating == null ? null : {
        samples: locating.samples("samples"),
        limits: contactSearch(locating.record("limits"))
      },
      placing: placing == null ? null : {
        limits: contactSearch(placing.record("limits")),
        samples: placing.samples("samples"),
        incoming: routeEdges(placing, "incoming"),
        outgoing: routeEdges(placing, "outgoing")
      },
      registration: registered == null ? null : registrationPolicy(registered),
      clamping: clamping == null ? null : seatingPolicy(clamping),
      doorPolicy: row.text("doorPolicy"),
      park: row.numbers("park"),
      simulationOnly: row.flag("simulationOnly"),
      ordinaryMissionCompatible: row.flag("ordinaryMissionCompatible"),
      stopPolicy: row.text("stopPolicy")
    };
  }

  static function routeEdges(row:TendingRecordReader, name:String):Array<TendingRouteEdge>
    return [for (edge in row.records(name)) {
      final policy = edge.optionalRecord("contactPolicy");
      {
        kind: edge.text("kind"),
        from: edge.numbers("from"),
        to: edge.numbers("to"),
        contactPolicy: policy == null ? null : guardLimits(policy),
        separating: edge.flag("separating"),
        stockOwner: edge.text("stockOwner"),
        jawOpeningMm: edge.number("jawOpeningMm")
      };
    }];

  static function guardLimits(row:TendingRecordReader):TendingGuardLimits {
    final beforePickup = row.optionalRecord("beforePickup");
    final beforeRelease = row.optionalRecord("beforeRelease");
    final approach = row.record("approach");
    return {
      expectedContacts: row.texts("expectedContacts"),
      beforePickup: beforePickup == null ? null : registrationPolicy(beforePickup),
      beforeRelease: beforeRelease == null ? null : contactSearch(beforeRelease),
      afterRelease: seatingPolicy(row.record("afterRelease")),
      afterClamp: seatingPolicy(row.record("afterClamp")),
      approach: {
        maxTravelMm: approach.number("maxTravelMm"),
        requireContactAtArrival: approach.optionalFlag("requireContactAtArrival"),
        supportConfirmationAfterRelease: approach.flag("supportConfirmationAfterRelease")
      },
      withdrawal: {maxTravelMm: row.record("withdrawal").number("maxTravelMm")},
      pathToleranceReserveMm: row.number("pathToleranceReserveMm"),
      numericalPenetrationLimitMm: row.number("numericalPenetrationLimitMm"),
      timeoutSeconds: row.integer("timeoutSeconds"),
      forceLimitN: row.optionalNumber("forceLimitN"),
      speedLimitMmPerSecond: row.optionalNumber("speedLimitMmPerSecond"),
      hardwareQualified: row.flag("hardwareQualified"),
      failureResponse: row.text("failureResponse")
    };
  }

  static function contactSearch(row:TendingRecordReader):TendingContactSearchPolicy return {
    commandCorridorClear: row.optionalFlag("commandCorridorClear"),
    clearanceMm: row.optionalNumber("clearanceMm"),
    contact: row.optionalText("contact"),
    restGapLimitMm: row.optionalNumber("restGapLimitMm"),
    expectedContacts: row.optionalTexts("expectedContacts"),
    entryFraction: row.optionalNumber("entryFraction"),
    minimumPresearchClearanceMm: row.optionalNumber("minimumPresearchClearanceMm"),
    sampleTravelMm: row.optionalNumber("sampleTravelMm"),
    returnCorridorClear: row.flag("returnCorridorClear"),
    returnPolicy: row.text("returnPolicy"),
    commandTravelMm: row.number("commandTravelMm"),
    forceLimitN: row.number("forceLimitN"),
    contactThresholdN: row.number("contactThresholdN"),
    commandSpeedMmPerSecond: row.number("commandSpeedMmPerSecond"),
    speedLimitMmPerSecond: row.number("speedLimitMmPerSecond"),
    totalPointSpeedLimitMmPerSecond: row.number("totalPointSpeedLimitMmPerSecond"),
    timeoutSeconds: row.number("timeoutSeconds"),
    numericalPenetrationLimitMm: row.number("numericalPenetrationLimitMm"),
    stableSamples: row.integer("stableSamples"),
    simulationOnly: row.flag("simulationOnly"),
    hardwareQualified: row.flag("hardwareQualified")
  };

  static function registrationPolicy(row:TendingRecordReader):TendingRegistrationPolicy {
    final extraction = row.optionalRecord("extraction");
    return {
      maximumPointMotionMm: row.number("maximumPointMotionMm"),
      positionToleranceMm: row.number("positionToleranceMm"),
      orientationToleranceRad: row.number("orientationToleranceRad"),
      extraction: extraction == null ? null : extractionPolicy(extraction),
      simulationOnly: row.flag("simulationOnly"),
      hardwareQualified: row.flag("hardwareQualified")
    };
  }

  static function extractionPolicy(row:TendingRecordReader):TendingExtractionPolicy return {
    clearanceXmm: row.number("clearanceXmm"),
    maximumStepMm: row.number("maximumStepMm"),
    slowSeparationDistanceMm: row.number("slowSeparationDistanceMm"),
    commandSpeedMmPerSecond: row.number("commandSpeedMmPerSecond"),
    forceLimitN: row.number("forceLimitN"),
    speedLimitMmPerSecond: row.number("speedLimitMmPerSecond"),
    totalPointSpeedLimitMmPerSecond: row.number("totalPointSpeedLimitMmPerSecond"),
    timeoutSeconds: row.number("timeoutSeconds"),
    airRejoinClearanceMm: row.number("airRejoinClearanceMm"),
    numericalPenetrationLimitMm: row.number("numericalPenetrationLimitMm"),
    simulationOnly: row.flag("simulationOnly"),
    hardwareQualified: row.flag("hardwareQualified")
  };

  static function seatingPolicy(row:TendingRecordReader):TendingSeatingPolicy return {
    supportContacts: row.texts("supportContacts"),
    positionToleranceMm: row.number("positionToleranceMm"),
    datum: row.text("datum"),
    requireSupportLoad: row.optionalFlag("requireSupportLoad"),
    orientationConstraint: row.optionalText("orientationConstraint"),
    orientationToleranceRad: row.number("orientationToleranceRad"),
    stableSamples: row.integer("stableSamples"),
    timeoutSeconds: row.number("timeoutSeconds"),
    minimumSupportForceN: row.number("minimumSupportForceN"),
    simulationOnly: row.flag("simulationOnly")
  };

  /** `object` with `changes` in place of its fields of those names; new names follow the existing ones. */
  public static function withFields(object:JsonObject, changes:Array<JsonField>):JsonObject {
    final result:Array<JsonField> = [for (field in object) {
      var kept = field;
      for (change in changes) {
        if (change.name == field.name) kept = change;
      }
      kept;
    }];
    for (change in changes) {
      if (!object.has(change.name)) result.push(change);
    }
    return JsonObject.of(result);
  }
}

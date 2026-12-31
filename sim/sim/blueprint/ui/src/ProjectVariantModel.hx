package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import materia.jobs.CamPostProcessor;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import std.Observable;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;

/** Summary of one attached overlay document declared by a project variant. */
typedef ProjectVariantAttachmentSummary = {
  final id:String;
  final label:String;
  final kind:String;
  final source:String;
}

/** Inspectable summary of a declarative variant declared in `materia.project.hxon`. */
typedef ProjectVariantSummary = {
  final id:String;
  final label:String;
  final summary:String;
  final kind:String;
  final rootId:String;
  final attachedDocumentIds:Array<String>;
  final attachedDocumentKinds:Array<String>;
  final attachments:Array<ProjectVariantAttachmentSummary>;
}

/**
 * Minimal document-session contract read by `ProjectVariantModel` for declarative project variant
 * switching, attached `.job.hxon` inspection, and shop-floor CAM export.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface ProjectVariantSessionSurface {
  public var generation:Int {
    get;
  }
  public var projectFilePath:Null<String> {
    get;
  }
  public var activeVariantId:Null<String> {
    get;
  }
  public var availableVariants:Array<ProjectVariantSummary> {
    get;
  }
  public function attachedContributorRecords():Array<AttachedDocumentRecord>;

  public function designProjectName():Null<String>;
  public function switchDesignVariant(variantId:Null<String>):Result<Void, String>;
}

/** Optional editor callbacks wired into `ProjectVariantModel` for simulation & UI refresh coordination. */
typedef ProjectVariantModelHooks = {
  ?isBlocked:() -> Bool,
  ?isSimulationActive:() -> Bool,
  ?isSimulationRunning:() -> Bool,
  ?stopSimulation:() -> Void,
  ?rebuildSimulation:() -> Result<Void, String>,
  ?runPlayMode:() -> Bool,
  ?onStateChanged:() -> Void
}

/** One selectable entry in the project variant switcher (either `"Bare Assembly"` or a declared project variant). */
typedef VariantChoice = {
  final id:Null<String>;
  final value:String;
  final label:String;
  final summary:String;
  final kind:String;
  final attachmentCount:Int;
  final attachmentKinds:Array<String>;
  final active:Bool;
}

/** Key-value technical summary row inside a declarative `.job.hxon` inspector card. */
typedef JobInspectorFact = {
  final label:String;
  final value:String;
}

/** One ordered operation, region, cut path, mission step, or bend station inside a `.job.hxon` card. */
typedef JobInspectorItem = {
  final id:String;
  final label:String;
  final detail:String;
}

/** Structured human-readable summary of one attached declarative `.job.hxon` contributor. */
typedef JobInspectorCard = {
  final kind:String;
  final kindLabel:String;
  final title:String;
  final subtitle:String;
  final sourcePath:Null<String>;
  final facts:Array<JobInspectorFact>;
  final itemsHeading:String;
  final items:Array<JobInspectorItem>;
}

/** Summary of the last shop-floor CAM / robot export executed from `ProjectVariantModel`. */
typedef CamExportSummary = {
  final kind:String;
  final format:String;
  final extension:String;
  final outputPath:String;
  final lineCount:Int;
  final estimatedCycleTimeSec:Float;
}

/** Complete read-only view-model snapshot rendered by `ProjectVariantPanel`. */
typedef ProjectVariantPanelSnapshot = {
  final hasProject:Bool;
  final projectName:String;
  final projectFilePath:Null<String>;
  final activeVariantId:Null<String>;
  final activeVariantLabel:String;
  final activeVariantSummary:String;
  final variants:Array<VariantChoice>;
  final jobCards:Array<JobInspectorCard>;
  final hasRunnableJob:Bool;
  final simulationActive:Bool;
  final simulationRunning:Bool;
  final canSwitch:Bool;
  final canRunJob:Bool;
  final canExportCam:Bool;
  final lastCamExport:Null<CamExportSummary>;
  final statusError:Null<String>;
  final switchAttempt:Int;
}

/**
 * Reactive desktop view-model for switching declarative `materia.project.hxon` variants and
 * dynamically inspecting attached `.job.hxon` runtime capabilities across all 5 registered job kinds.
 */
class ProjectVariantModel implements Observable {
  public static inline final BARE_VARIANT_VALUE = "__bare__";
  public static inline final BARE_VARIANT_LABEL = "Bare Assembly";

  public private(set) var revision:Int = 0;
  public private(set) var statusError:Null<String> = null;
  public private(set) var lastCamExport:Null<CamExportSummary> = null;
  public private(set) var switchAttempt:Int = 0;
  var errorGeneration:Int = -1;
  var exportGeneration:Int = -1;

  @:unobservable final sessionProvider:() -> ProjectVariantSessionSurface;
  @:unobservable final hooks:ProjectVariantModelHooks;

  public function new(sessionProvider:() -> ProjectVariantSessionSurface, ?hooks:ProjectVariantModelHooks) {
    this.sessionProvider = sessionProvider;
    this.hooks = hooks ?? {};
  }

  /** Convenience factory binding directly to a single `ProjectVariantSessionSurface`. */
  public static function forSession(session:ProjectVariantSessionSurface,
      ?hooks:ProjectVariantModelHooks):ProjectVariantModel {
    return ProjectVariantModel(() -> session, hooks);
  }

  /** Capture a pure, immutable snapshot of the active project's variants and attached `.job.hxon` cards. */
  public function snapshot():ProjectVariantPanelSnapshot {
    final _ = revision;
    final session = sessionProvider();
    final gen = session.generation;
    final projectFile = session.projectFilePath;
    final declared = session.availableVariants;
    final hasProject = projectFile != null && declared.length > 0;
    final activeId = session.activeVariantId;
    final projectName = session.designProjectName() ?? fallbackProjectName(projectFile);
    final blocked = hooks.isBlocked != null && hooks.isBlocked();
    final simActive = hooks.isSimulationActive != null && hooks.isSimulationActive();
    final simRunning = hooks.isSimulationRunning != null && hooks.isSimulationRunning();
    final visibleError = errorGeneration == gen ? statusError : null;
    final visibleExport = exportGeneration == gen ? lastCamExport : null;

    final choices:Array<VariantChoice> = [];
    var activeLabel = BARE_VARIANT_LABEL;
    var activeSummary = "Root assembly without attached process jobs.";
    if (hasProject) {
      choices.push({
        id: null,
        value: BARE_VARIANT_VALUE,
        label: BARE_VARIANT_LABEL,
        summary: activeSummary,
        kind: "bare",
        attachmentCount: 0,
        attachmentKinds: [],
        active: activeId == null
      });
      for (variant in declared) {
        final isActive = activeId == variant.id;
        if (isActive) {
          activeLabel = variant.label;
          activeSummary = variant.summary;
        }
        choices.push(toVariantChoice(variant, isActive));
      }
    }

    final cards = describeAttachedJobs(session);
    return {
      hasProject: hasProject,
      projectName: projectName,
      projectFilePath: projectFile,
      activeVariantId: activeId,
      activeVariantLabel: activeLabel,
      activeVariantSummary: activeSummary,
      variants: choices,
      jobCards: cards,
      hasRunnableJob: cards.length > 0,
      simulationActive: simActive,
      simulationRunning: simRunning,
      canSwitch: hasProject && !blocked,
      canRunJob: hasProject && !blocked,
      canExportCam: hasProject && cards.length > 0 && !blocked,
      lastCamExport: visibleExport,
      statusError: visibleError,
      switchAttempt: switchAttempt
    };
  }

  /**
   * Switch the active declarative variant (`null` or `BARE_VARIANT_VALUE` selects `Bare Assembly`).
   * Stops any active simulation cleanly, calls `session.switchDesignVariant`, refreshes state, and
   * optionally rebuilds simulation via `DeclarativeJobBridge` without leaking native handles.
   */
  public function selectVariant(variantId:Null<String>, rebuildSimulation:Bool = false):Result<Void, String> {
    final session = sessionProvider();
    switchAttempt++;
    if (hooks.isBlocked != null && hooks.isBlocked()) {
      final msg = "Finish the active dialog or file operation before switching variants";
      recordError(session, msg);
      return Err(msg);
    }
    final normalized = normalizeVariantId(variantId);
    final wasSimulating = hooks.isSimulationActive != null && hooks.isSimulationActive();
    if (wasSimulating && hooks.stopSimulation != null) {
      hooks.stopSimulation();
    }
    switch session.switchDesignVariant(normalized) {
      case Err(reason):
        recordError(session, reason);
        return Err(reason);
      case Ok(_):
        statusError = null;
        errorGeneration = -1;
        lastCamExport = null;
        exportGeneration = -1;
        revision++;
        notifyChanged();
        if ((wasSimulating || rebuildSimulation) && hooks.rebuildSimulation != null) {
          if (hooks.rebuildSimulation() is Err(simErr)) {
            recordError(session, simErr);
            return Err(simErr);
          }
        }
        return Ok();
    }
  }

  /** Cycle to the next available project variant (`Bare Assembly` -> declared variants -> `Bare Assembly`). */
  public function cycleNextVariant():Result<Void, String> {
    final session = sessionProvider();
    final declared = session.availableVariants;
    if (declared.length == 0) {
      final msg = "No project variants are declared for the active document";
      recordError(session, msg);
      return Err(msg);
    }
    final order:Array<Null<String>> = [null];
    for (variant in declared) order.push(variant.id);
    final current = session.activeVariantId;
    var index = 0;
    for (i in 0...order.length) {
      if (order[i] == current) {
        index = i;
        break;
      }
    }
    final nextId = order[(index + 1) % order.length];
    return selectVariant(nextId);
  }

  /** Launch or stop live Play Mode for the active variant's attached job. */
  public function runJob():Bool {
    if (statusError != null) clearError();
    final runner = hooks.runPlayMode;
    return runner != null && runner();
  }

  /**
   * Export shop-floor CAM / robot code for the active variant's attached declarative job.
   * Defaults to `<projectDir>/out/<variantId>.<ext>` when `outputPath` is omitted, and records
   * the resulting summary for display in `ProjectVariantPanel`.
   */
  public function exportActiveJobCam(?outputPath:String, ?format:String):Result<CamExportSummary, String> {
    final session = sessionProvider();
    if (hooks.isBlocked != null && hooks.isBlocked()) {
      final msg = "Finish the active dialog or file operation before exporting CAM";
      recordError(session, msg);
      return Err(msg);
    }

    var jobPayload:Null<ExtensionCapability> = null;
    for (record in session.attachedContributorRecords()) {
      final candidate = record.payload;
      if (candidate != null && CamPostProcessor.defaultFormat(candidate) != null) {
        jobPayload = candidate;
        break;
      }
    }
    if (jobPayload == null) {
      final msg = "No declarative process job is attached to the active variant";
      recordError(session, msg);
      return Err(msg);
    }

    final posted = switch CamPostProcessor.post(jobPayload, format) {
      case Ok(res): res;
      case Err(reason):
        recordError(session, reason);
        return Err(reason);
    };

    final trimmedOut = outputPath?.trim() ?? "";
    final destPath = if (trimmedOut != "") {
      trimmedOut;
    } else {
      final projectDir = projectDirectoryOf(session.projectFilePath) ?? ".";
      final variantSlug = sanitizeFileSlug(session.activeVariantId ?? "job");
      Path.of(projectDir).join("out").join('$variantSlug.${posted.extension}').toString();
    };

    final parent = Path.of(destPath).parent();
    if (parent != null && parent.toString() != "") {
      if (BlueprintAssemblyExport.ensureDirectory(parent.toString()) is Err(err)) {
        recordError(session, err);
        return Err(err);
      }
    }
    if (Files.writeAtomicText(destPath, posted.programText) is Err(err)) {
      final msg = 'Cannot write CAM output "$destPath": ${err.describe()}';
      recordError(session, msg);
      return Err(msg);
    }

    final summary:CamExportSummary = {
      kind: posted.kind,
      format: posted.format,
      extension: posted.extension,
      outputPath: destPath,
      lineCount: posted.lineCount,
      estimatedCycleTimeSec: posted.estimatedCycleTimeSec
    };
    statusError = null;
    errorGeneration = -1;
    lastCamExport = summary;
    exportGeneration = session.generation;
    revision++;
    notifyChanged();
    return Ok(summary);
  }

  /** Dismiss the active error banner. */
  public function clearError():Void {
    statusError = null;
    errorGeneration = -1;
    revision++;
    notifyChanged();
  }

  /** Dynamically inspect `session.attachedContributors` across all 5 registered declarative job attachment types. */
  public static function describeAttachedJobs(session:ProjectVariantSessionSurface):Array<JobInspectorCard> {
    final projectDir = projectDirectoryOf(session.projectFilePath);
    final cards:Array<JobInspectorCard> = [];
    for (record in session.attachedContributorRecords()) {
      final card = describeContributor(record, projectDir);
      if (card != null) cards.push(card);
    }
    return cards;
  }

  static function describeContributor(record:AttachedDocumentRecord,
      projectDir:Null<String>):Null<JobInspectorCard> {
    final payload = record.payload;
    if (payload == null) return null;
    if (payload is MachiningJobAttachment) return describeMachining(payload, record.path, projectDir);
    if (payload is PrintJobAttachment) return describePrint(payload, record.path, projectDir);
    if (payload is WireCutJobAttachment) return describeWireCut(payload, record.path, projectDir);
    if (payload is MissionJobAttachment) return describeMission(payload, record.path, projectDir);
    if (payload is PressBrakeJobAttachment) return describePressBrake(payload, record.path, projectDir);
    return null;
  }

  static function describeMachiningTool(diameter:Null<Float>, flutes:Null<Int>, rpm:Null<Float>,
      catalog:Null<String>):String {
    if (diameter != null && flutes != null && rpm != null)
      return 'Ø${fmtNum(diameter)} mm ${flutes}F @ ${fmtNum(rpm)} rpm';
    return catalog ?? "catalog tool";
  }

  static function numberOrAuto(value:Null<Float>):String return value == null ? "auto" : fmtNum(value);

  static function describeMachining(att:MachiningJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final toolLabels = [
      for (t in att.tools) describeMachiningTool(t.diameter, t.flutes, t.rpm, t.catalog)
    ];
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Stock",
        value: '${fmtNum(att.stock.x)} × ${fmtNum(att.stock.y)} × ${fmtNum(att.stock.z)} mm (${att.stock.material})'
      },
      {
        label: "Tools",
        value: '${att.tools.length}' + (toolLabels.length > 0 ? ' · ${toolLabels.join("; ")}' : "")
      },
      {label: "Operations", value: '${att.operations.length}'},
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});
    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.operations.length) {
      final op = att.operations[idx];
      final stepdownNote = op.stepdown != null ? ' · step ${fmtNum(op.stepdown)} mm' : "";
      items.push({
        id: op.id,
        label: '${idx + 1}. ${op.label} [${op.kind}]',
        detail: 'Tool #${op.toolId} · depth ${numberOrAuto(op.depth)} mm$stepdownNote · ${numberOrAuto(op.feedrate)} mm/min'
      });
    }
    return {
      kind: "machining-job",
      kindLabel: "Machining Job",
      title: att.label,
      subtitle: '${att.stock.material} · ${att.tools.length} tool${plural(att.tools.length)} · ${att.operations.length} op${plural(att.operations.length)}',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Operations (${att.operations.length})',
      items: items
    };
  }

  static function describePrint(att:PrintJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    var maxHeightMm = 0.0;
    for (region in att.regions) {
      final top = region.origin[2] + region.height;
      if (top > maxHeightMm) maxHeightMm = top;
    }
    var maxMoveLayer = 0;
    for (mv in att.moves) {
      if (mv.layer > maxMoveLayer) maxMoveLayer = mv.layer;
    }
    final regionLayers = att.extruder.layerHeight > 0.0 && maxHeightMm > 0.0
      ? Math.ceil(maxHeightMm / att.extruder.layerHeight) : 0;
    final layerCount = regionLayers > maxMoveLayer ? regionLayers : maxMoveLayer;
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final layerSummary =
      '$layerCount layer${plural(layerCount)} · ${att.regions.length} region${plural(att.regions.length)}'
      + (att.moves.length > 0 ? ' · ${att.moves.length} moves' : "");

    final facts:Array<JobInspectorFact> = [
      {
        label: "Filament",
        value: '${att.filament.material} · Ø${fmtNum(att.filament.diameter)} mm · ${fmtNum(att.filament.nozzleTemp)} °C / ${fmtNum(att.filament.bedTemp)} °C bed'
      },
      {
        label: "Nozzle / Layer",
        value: 'Ø${fmtNum(att.extruder.nozzleDiameter)} mm nozzle · ${fmtNum(att.extruder.layerHeight)} mm layer · ${fmtNum(att.extruder.printSpeed)} mm/s'
      },
      {
        label: "Build Volume",
        value: '${fmtNum(att.bed.x)} × ${fmtNum(att.bed.y)} × ${fmtNum(att.bed.z)} mm'
      },
      {label: "Layers / Regions", value: layerSummary},
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.regions.length) {
      final r = att.regions[idx];
      items.push({
        id: r.id,
        label: '${idx + 1}. ${r.label} [${r.kind}]',
        detail: '${fmtNum(r.x)} × ${fmtNum(r.y)} × ${fmtNum(r.height)} mm · ${r.walls} walls · ${fmtNum(r.infill)}% infill'
      });
    }
    return {
      kind: "print-job",
      kindLabel: "3D Print Job",
      title: att.label,
      subtitle: '${att.filament.material} · Ø${fmtNum(att.extruder.nozzleDiameter)} mm · ${fmtNum(att.extruder.layerHeight)} mm layer · $layerCount layers',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Regions (${att.regions.length})',
      items: items
    };
  }

  static function describeWireCut(att:WireCutJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    var totalWaypoints = 0;
    for (cut in att.cuts) totalWaypoints += cut.waypoints.length;
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Foam Block",
        value: '${fmtNum(att.stock.x)} × ${fmtNum(att.stock.y)} × ${fmtNum(att.stock.span)} mm (${att.stock.material})'
      },
      {
        label: "Hot Wire",
        value: 'kerf ${fmtNum(att.wire.kerf)} mm · ${fmtNum(att.wire.temperature)} °C · ${fmtNum(att.wire.feedrate)} mm/min'
      },
      {
        label: "4-Axis Waypoints",
        value: '$totalWaypoints synced XY/UV waypoints (${att.cuts.length} cut${plural(att.cuts.length)})'
      },
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.cuts.length) {
      final cut = att.cuts[idx];
      items.push({
        id: cut.id,
        label: '${idx + 1}. ${cut.label}',
        detail: '${cut.waypoints.length} synchronized 4-axis waypoints'
      });
    }
    return {
      kind: "wirecut-job",
      kindLabel: "Hot-Wire Cut Job",
      title: att.label,
      subtitle: '${att.stock.material} · kerf ${fmtNum(att.wire.kerf)} mm · $totalWaypoints waypoints',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Cut Paths (${att.cuts.length})',
      items: items
    };
  }

  static function describeMission(att:MissionJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final jointLabels = [for (j in att.joints) '${j.name.toUpperCase()} (${j.kind})'];
    final stepKinds:Array<String> = [];
    for (step in att.steps) {
      if (!stepKinds.contains(step.kind)) stepKinds.push(step.kind);
    }
    final toolDetail = '${att.tool.mode} · ${att.tool.label} · ${fmtNum(att.tool.defaultSpeedMmS)} mm/s';
    final wsReach = att.workspace.maxReachMm != null ? ' · reach ${fmtNum(att.workspace.maxReachMm)} mm' : "";
    final facts:Array<JobInspectorFact> = [
      {label: "Tool Mode", value: toolDetail},
      {
        label: "Bound Joints",
        value: '${att.joints.length}' + (jointLabels.length > 0 ? ' · ${jointLabels.join(", ")}' : "")
      },
      {
        label: "Steps",
        value: '${att.steps.length} (${stepKinds.join(", ")})'
      },
      {
        label: "Workspace",
        value: '${fmtNum(att.workspace.x)} × ${fmtNum(att.workspace.y)} × ${fmtNum(att.workspace.z)} mm$wsReach'
      }
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.steps.length) {
      final step = att.steps[idx];
      final parts:Array<String> = ['${fmtNum(step.speedMmS)} mm/s'];
      if (step.durationS != null) parts.push('${fmtNum(step.durationS)} s');
      if (step.torqueNm != null) parts.push('${fmtNum(step.torqueNm)} Nm');
      if (step.jointTargets.length > 0) parts.push('${step.jointTargets.length} joint targets');
      if (step.toolActive) parts.push("tool active");
      items.push({
        id: step.id,
        label: '${idx + 1}. ${step.label} [${step.kind}]',
        detail: parts.join(" · ")
      });
    }
    return {
      kind: "robot-mission",
      kindLabel: "Robot Mission",
      title: att.label,
      subtitle: 'Mode: ${att.tool.mode} · ${att.joints.length} bound joint${plural(att.joints.length)} · ${att.steps.length} step${plural(att.steps.length)}',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Mission Steps (${att.steps.length})',
      items: items
    };
  }

  static function describePressBrake(att:PressBrakeJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final angles = [for (b in att.bends) '${fmtNum(b.angleDeg)}°'];
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Sheet Blank",
        value: '${att.sheet.material} · ${fmtNum(att.sheet.thicknessMm)} mm × ${fmtNum(att.sheet.widthMm)} mm × ${fmtNum(att.sheet.lengthMm)} mm'
      },
      {
        label: "Bend Stations",
        value: '${att.bends.length} (${angles.join(", ")})'
      },
      {
        label: "Peak Tonnage",
        value: '${fmtNum(att.maxTonnageT)} t (air bending)'
      },
      {
        label: "Max Ram Stroke",
        value: '${fmtNum(att.maxStrokeMm)} mm'
      },
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.bends.length) {
      final b = att.bends[idx];
      items.push({
        id: b.id,
        label: '${idx + 1}. ${b.label} (${fmtNum(b.angleDeg)}°)',
        detail: 'V-die ${fmtNum(b.vDieOpeningMm)} mm · ${fmtNum(b.requiredTonnageT)} t · stroke ${fmtNum(b.ramStrokeMm)} mm · X ${fmtNum(b.backgaugeXMm)} mm'
      });
    }
    return {
      kind: "press-brake-job",
      kindLabel: "Press Brake Job",
      title: att.label,
      subtitle: '${att.sheet.material} · ${att.bends.length} bend${plural(att.bends.length)} · ${fmtNum(att.maxTonnageT)} t · ${fmtNum(att.maxStrokeMm)} mm stroke',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Bend Stations (${att.bends.length})',
      items: items
    };
  }

  function recordError(session:ProjectVariantSessionSurface, message:String):Void {
    statusError = message;
    errorGeneration = session.generation;
    revision++;
    notifyChanged();
  }

  function notifyChanged():Void {
    final cb = hooks.onStateChanged;
    if (cb != null) cb();
  }

  static function toVariantChoice(variant:ProjectVariantSummary, active:Bool):VariantChoice {
    final kinds = [for (k in variant.attachedDocumentKinds) if (k != "") k];
    return {
      id: variant.id,
      value: variant.id,
      label: variant.label,
      summary: variant.summary,
      kind: variant.kind,
      attachmentCount: variant.attachments.length,
      attachmentKinds: kinds,
      active: active
    };
  }

  static function normalizeVariantId(variantId:Null<String>):Null<String> {
    if (variantId == null) return null;
    final trimmed = variantId.trim();
    if (trimmed == "" || trimmed == BARE_VARIANT_VALUE) return null;
    return trimmed;
  }

  static function formatAxis(name:String, joint:Null<String>, stage:Null<String>):String {
    final refs:Array<String> = [];
    if (joint != null && joint != "") refs.push('#$joint');
    if (stage != null && stage != "") refs.push(stage);
    final label = name.toUpperCase();
    return refs.length > 0 ? '$label (${refs.join("/")})' : label;
  }

  static function projectDirectoryOf(projectFile:Null<String>):Null<String> {
    if (projectFile == null || projectFile == "") return null;
    return Path.of(projectFile).parent()?.toString();
  }

  static function resolveSourcePath(attPath:Null<String>, recordPath:String,
      projectDir:Null<String>):Null<String> {
    final raw = if (attPath != null && attPath != "") attPath else if (recordPath != "") recordPath else null;
    if (raw == null) return null;
    if (projectDir != null && projectDir != "") {
      final prefix = projectDir.endsWith("/") ? projectDir : projectDir + "/";
      if (raw.startsWith(prefix)) return raw.slice(prefix.endIndex());
    }
    return Path.of(raw).name();
  }

  static function fallbackProjectName(projectFile:Null<String>):String {
    if (projectFile == null || projectFile == "") return "Project";
    return Path.of(projectFile).name();
  }

  static function sanitizeFileSlug(raw:String):String {
    final buf = StringBuilder();
    for (cp in raw.trim().codePoints()) {
      final isUpper = cp >= 65 && cp <= 90;
      final isLower = cp >= 97 && cp <= 122;
      final isDigit = cp >= 48 && cp <= 57;
      if (isUpper) {
        buf.appendChar(cp + 32);
      } else if (isLower || isDigit || cp == 45 || cp == 95) {
        buf.appendChar(cp);
      } else {
        buf.appendChar(45);
      }
    }
    final cleaned = buf.toString();
    return cleaned == "" ? "job" : cleaned;
  }

  static function plural(count:Int):String return count == 1 ? "" : "s";

  static function fmtNum(value:Float):String {
    final rounded = value.roundTo(2);
    final whole = Math.floor(rounded + 0.5);
    if (Math.abs(rounded - whole) < 1e-6 && Math.abs(whole) < 1e9) {
      return '$whole';
    }
    return '$rounded';
  }
}

/** The design variant surface of a session. */
class ProjectVariantSessions {
  public static final KEY = ExtensionKey<ProjectVariantSessionSurface>("blueprint.variant-session",
    raw -> raw as? ProjectVariantSessionSurface);

  /** The capability attached to `owner`, or `owner` itself when it implements the interface; null otherwise. */
  @:borrowed public static function of(owner:Null<DocumentSessionSurface>):Null<ProjectVariantSessionSurface> {
    return owner == null ? null : owner.extensions.get(KEY) ?? (owner as? ProjectVariantSessionSurface);
  }
}

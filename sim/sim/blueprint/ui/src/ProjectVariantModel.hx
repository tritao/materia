package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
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
 * inspecting the attached `.job.hxon` runtime capabilities through `VariantJobContributor`s.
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
  @:unobservable final jobs:() -> Array<VariantJobContributor>;
  @:unobservable final hooks:ProjectVariantModelHooks;

  /** `jobs` supplies who can inspect and post the attached job documents; it is asked on each use. */
  public function new(sessionProvider:() -> ProjectVariantSessionSurface,
      jobs:() -> Array<VariantJobContributor>, ?hooks:ProjectVariantModelHooks) {
    this.sessionProvider = sessionProvider;
    this.jobs = jobs;
    this.hooks = hooks ?? {};
  }

  /** Convenience factory binding directly to a single `ProjectVariantSessionSurface`. */
  public static function forSession(session:ProjectVariantSessionSurface,
      jobs:Array<VariantJobContributor>, ?hooks:ProjectVariantModelHooks):ProjectVariantModel {
    return ProjectVariantModel(() -> session, () -> jobs, hooks);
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

    var found:Null<{contributor:VariantJobContributor, payload:ExtensionCapability}> = null;
    final contributors = jobs();
    for (record in session.attachedContributorRecords()) {
      final payload = record.payload;
      if (payload == null) continue;
      final contributor = contributors.find(candidate -> candidate.canPost(payload));
      if (contributor != null) {
        found = {contributor: contributor, payload: payload};
        break;
      }
    }
    if (found == null) {
      final msg = "No declarative process job is attached to the active variant";
      recordError(session, msg);
      return Err(msg);
    }

    final posted = switch found.contributor.post(found.payload, format) {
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

  /** The inspector cards the job contributors make of the documents attached to `session`. */
  function describeAttachedJobs(session:ProjectVariantSessionSurface):Array<JobInspectorCard> {
    final projectDir = projectDirectoryOf(session.projectFilePath);
    final contributors = jobs();
    final cards:Array<JobInspectorCard> = [];
    for (record in session.attachedContributorRecords()) {
      for (contributor in contributors) {
        final card = contributor.describe(record, projectDir);
        if (card != null) {
          cards.push(card);
          break;
        }
      }
    }
    return cards;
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

  static function projectDirectoryOf(projectFile:Null<String>):Null<String> {
    if (projectFile == null || projectFile == "") return null;
    return Path.of(projectFile).parent()?.toString();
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

package materia.cabinetry.ui;

import app.core.ui.SceneEditSurface;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import haxeon.platform.event.EventPump;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.host.EventPumpScheduler;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import materia.arch.Plan;
import materia.bim.ui.ArchitectureSession;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.CncHoldDownMode;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.HoldDownStrategy;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelCnc.SheetCncProgram;
import materia.cabinetry.PanelNesting.NestedSheet;
import materia.cabinetry.PanelNesting.NestingResult;
import materia.cabinetry.PanelTargetMesh;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.process.cnc.StockSimulationSession.StockSimulationVerification;
import materia.machine.stock.ui.StockSimulationKind;
import materia.machine.stock.ui.StockSimulationKind.StockSimulationStore;
import materia.machine.stock.ui.StockSimulationRenderContributor;
import std.Observable;
import std.async.Future;
import std.async.Scheduler;
import std.text.Numbers;
import std.thread.Guarded;

/** Result of generating and 3D-verifying one nested cabinetry CNC sheet via `materia.stock`. */
struct CabinetryCncSheetCheck {
  public final sheet:NestedSheet;
  public final program:SheetCncProgram;
  public final verification:StockSimulationVerification;
  public final summary:String;
}

/** Multi-sheet cabinetry CNC verification output, owning `session` for the previewed sheet. */
typedef CabinetryCncPreviewResult = {
  final checks:Array<CabinetryCncSheetCheck>;
  final previewCheck:CabinetryCncSheetCheck;
  final session:StockSimulationSession;
  final summary:String;
}

/** Optional configuration for cabinetry CNC sheet verification. */
struct CabinetryCncVerifyOptions {
  public final previewIndex:Int = 0;
  public final profile:Null<RouterProfile> = null;
  public final spacing:Null<Float> = null;
}

/** Callbacks for `CabinetryCncExtension.verifyWithGuard`. */
typedef CabinetryCncGuardCallbacks = {
  final stillValid:() -> Bool;
  final onComplete:(Result<CabinetryCncPreviewResult, String>) -> Void;
  @:optional final onStaleDisposed:(Bool) -> Void;
}

private typedef MillworkSourceContext = {
  final planProvider:() -> Null<Plan>;
  final jobStateProvider:() -> Null<CabinetryCncJobState>;
}

/**
 * Per-document in-flight guard and CNC nesting cache for off-thread cabinetry CNC verification,
 * stored in `DocumentSessionSurface.extensions` so closing or replacing the document automatically
 * invalidates any worker still running, clears cached nesting, and disposes its finished
 * `StockSimulationSession`.
 */
class CabinetryCncJobState implements Observable implements std.Disposable {
  public static final DOC_KEY = ExtensionKey<CabinetryCncJobState>("materia.cabinetry-cnc.jobs",
    raw -> raw as? CabinetryCncJobState);

  public private(set) var running:Bool = false;
  public private(set) var generation:Int = 0;
  public private(set) var disposed:Bool = false;
  /** Session-scoped CNC hold-down mode (`Tabs`, `OnionSkin`, or `None`). */
  public var holdDownMode:CncHoldDownMode = CncHoldDownMode.Tabs;
  @:unobservable var cancelFlag:Null<Guarded<Bool>> = null;
  @:unobservable var cachedPlan:Null<Plan> = null;
  @:unobservable var cachedProfile:Null<RouterProfile> = null;
  @:unobservable var cachedNesting:Null<NestingResult> = null;

  public function new() {}

  /** Active CNC router profile for this session (`OnionSkin` -> `vacuumTable`, `Tabs` -> `shopFloor`). */
  public function profile():RouterProfile return switch holdDownMode {
    case OnionSkin: CabinetryCncExtension.vacuumTableProfile();
    case Tabs: CabinetryCncExtension.defaultProfile();
    case None: CabinetryCncExtension.defaultProfile() with {holdDown: HoldDownStrategy.None};
  };

  /**
   * Returns the CNC-safe `NestingResult` for `(plan, profile)`, reusing the cached result when the
   * same immutable `Plan` instance and `RouterProfile` are queried again (e.g. Inspector sheet switches).
   */
  public function nestingFor(plan:Plan, profile:RouterProfile):Null<NestingResult> {
    if (!disposed && cachedPlan == plan && cachedProfile == profile) return cachedNesting;
    final nesting = BuildingMillwork.analyzeForCnc(plan, profile).nesting;
    if (!disposed) {
      cachedPlan = plan;
      cachedProfile = profile;
      cachedNesting = nesting;
    }
    return nesting;
  }

  /** Starts a job if idle and not disposed, returning its generation token and cooperative cancel flag. */
  public function tryBegin():Null<{generation:Int, cancel:Guarded<Bool>}> {
    if (disposed || running) return null;
    running = true;
    generation++;
    final cancel = Guarded(false);
    cancelFlag = cancel;
    return {generation: generation, cancel: cancel};
  }

  /**
   * Completes the job identified by `expectedGeneration`. Returns `true` only when still live and
   * matching `expectedGeneration` (clearing `running`); otherwise leaves newer/disposed state untouched.
   */
  public function finish(expectedGeneration:Int):Bool {
    if (disposed || generation != expectedGeneration) return false;
    running = false;
    cancelFlag = null;
    return true;
  }

  /** Cancels and invalidates any in-flight job so its completion disposes its session without applying. */
  public function invalidate():Void {
    cancelFlag?.replace(true);
    cancelFlag = null;
    generation++;
    running = false;
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    cachedPlan = null;
    cachedProfile = null;
    cachedNesting = null;
    invalidate();
  }
}

/**
 * Bridges BIM cabinetry millwork (`BuildingMillwork` + `PanelCnc`) into the desktop editor's
 * 3D `materia.stock` simulation and `CamJobToolpathOverlay` ribbons without pulling native
 * `materia-stock` into pure-data `materia-cabinetry` or Wasm-GC `materia.bim.ui`, and without
 * pulling AEC packages into `materia-machine-ui`.
 */
class CabinetryCncExtension implements EditorExtension {
  public static inline final COMMAND_PREVIEW = "aec.preview-millwork-cnc";
  public static inline final MILLWORK_URI_PREFIX = "millwork://sheet/";
  static inline final MILLWORK_SCHEME = "millwork://";

  public function new() {}

  /** Durable source URI for 1-based nested millwork `sheetIndex` (e.g. `"millwork://sheet/1"`). */
  public static function sheetUri(sheetIndex:Int):String return MILLWORK_URI_PREFIX + sheetIndex;

  /** Parses the 1-based sheet index from a `"millwork://sheet/<n>"` URI, or returns `null`. */
  public static function parseSheetIndex(uri:String):Null<Int> {
    if (!uri.startsWith(MILLWORK_URI_PREFIX)) return null;
    final tail = uri.removePrefix(MILLWORK_URI_PREFIX);
    final parsed:Null<Int> = switch Int.parse(tail) {
      case Ok(value): value;
      case Err(_): null;
    };
    return parsed != null && parsed >= 1 && '$parsed' == tail ? parsed : null;
  }

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.cabinetry-cnc", displayName: "Cabinetry CNC preview",
      dependsOn: ["materia.bim.ui", "materia.machine.stock.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("bim", () -> WorkbenchContribution(commandIds: [COMMAND_PREVIEW],
      registerCommands:, kinds: [StockSimulationKind()], onDocumentChanged: attachToHost,
      onDispose: invalidateHostJobs));

  public function onHostInit(host:WorkbenchHost):Void attachToHost(host);

  /** Registers the `"millwork://"` source resolver and live sheet-switcher inspector properties on `scene`. */
  public static function attachToScene(scene:SceneEditSurface, escaping planProvider:() -> Null<Plan>,
      ?jobStateProvider:() -> Null<CabinetryCncJobState>):Void {
    final fallbackState = jobStateProvider == null ? CabinetryCncJobState() : null;
    final ctx:MillworkSourceContext = {
      planProvider: planProvider,
      jobStateProvider: jobStateProvider ?? () -> fallbackState
    };
    final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    store.registerSourceResolver(MILLWORK_SCHEME, uri -> resolveMillworkUri(ctx, uri));
    store.registerSourcePropertyProvider(MILLWORK_SCHEME,
      (stockScene, id, source, prefix) -> millworkProperties(stockScene, id, source, prefix, ctx));
  }

  static function attachToHost(host:WorkbenchHost):Void {
    final scene = host.sceneSurface as? SceneEditSurface;
    if (scene != null) {
      attachToScene(scene, () -> host.documentSession.extensions.get(ArchitectureSession.DOC_KEY)?.plan,
        () -> host.documentSession.extensions.getOrCreate(CabinetryCncJobState.DOC_KEY,
        () -> CabinetryCncJobState()));
    }
  }

  static function invalidateHostJobs(host:WorkbenchHost):Void {
    host.documentSession.extensions.get(CabinetryCncJobState.DOC_KEY)?.invalidate();
  }

  static function hostEventPump(host:WorkbenchHost):Null<EventPump>
    return host.extensions.get(HostServices.TABS)?.eventPump() ?? host.files?.host?.events;

  static function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    function architecture():Null<ArchitectureSession>
      return host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
    function stockScene():Null<SceneEditSurface>
      return host.sceneSurface as? SceneEditSurface;
    function isJobRunning():Bool
      return host.documentSession.extensions.get(CabinetryCncJobState.DOC_KEY)?.running == true;

    commands.register(Command(COMMAND_PREVIEW, "Millwork: 3D CNC sheet preview & verify", () -> {
      final arch = architecture();
      final scene = stockScene();
      if (arch == null || scene == null) return;
      final capturedSession = host.documentSession;
      final capturedSessionGen = capturedSession.generation;
      final jobState = capturedSession.extensions.getOrCreate(CabinetryCncJobState.DOC_KEY,
        () -> CabinetryCncJobState());
      if (jobState.running) {
        host.log("Millwork CNC verification is already running");
        return;
      }
      if (jobState.disposed) return;

      final originalPlan = arch.plan;
      final events = hostEventPump(host);
      final scheduler:Null<Scheduler> = events == null ? null : EventPumpScheduler(events);
      if (scheduler != null) host.log("Millwork CNC: verifying nested sheets in background…");

      final started = verifyWithGuard(scheduler, jobState, originalPlan, {
        stillValid: () -> host.documentSession == capturedSession
          && host.documentSession.generation == capturedSessionGen
          && architecture() == arch
          && stockScene() == scene
          && !host.isDocumentBlocked(),
        onComplete: result -> finishCommandPreview(host, arch, scene, originalPlan, result),
        onStaleDisposed: _ -> if (!jobState.disposed) host.invalidateView()
      });
      if (started && scheduler != null) host.invalidateView();
    }, null, () -> !host.isDocumentBlocked() && !host.isSimulationActive() && !isJobRunning()
      && architecture() != null && stockScene()?.canCreate() == true, isJobRunning));
  }

  static function finishCommandPreview(host:WorkbenchHost, arch:ArchitectureSession,
      scene:SceneEditSurface, originalPlan:Plan,
      result:Result<CabinetryCncPreviewResult, String>):Void {
    final preview = switch result {
      case Ok(value): value;
      case Err(reason):
        host.reportFailure("Millwork CNC: " + reason);
        host.invalidateView();
        return;
    };
    final sheet = preview.previewCheck.sheet;
    final uri = sheetUri(sheet.sheetIndex);
    final size = {
      width: preview.session.width,
      height: preview.session.height,
      depth: preview.session.depth
    };
    final label = sheetLabel(sheet);
    final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    store.offer(uri, preview.session);
    defer store.withdraw(uri);
    var created = false;
    host.runSceneEdit("Could not open 3D cabinetry CNC preview", () -> {
      created = StockSimulationKind.createStockSimulation(scene, uri, size, label);
      return created;
    });
    if (created) {
      final summary = arch.plan != originalPlan
        ? preview.summary + " (note: building was edited while verifying)" : preview.summary;
      host.log(summary);
    }
    host.invalidateView();
  }

  /** Default desktop 3D verification profile: full shop-floor LinuxCNC (T2 5 mm pins, T3 35 mm hinges, T1 dados). */
  public static function defaultProfile():RouterProfile return RouterProfile.shopFloor("linuxcnc");

  /** Vacuum-table desktop 3D verification profile: 0.3 mm onion-skin + ramped entries + full shop-floor boring. */
  public static function vacuumTableProfile():RouterProfile return RouterProfile.vacuumTable("linuxcnc");

  static function activeProfile(?jobState:CabinetryCncJobState):RouterProfile
    return jobState?.profile() ?? defaultProfile();

  static function sheetLabel(sheet:NestedSheet):String
    return 'Sheet ${sheet.sheetIndex} · ${sheet.thicknessMm}mm';

  static function resolveNesting(plan:Plan, profile:RouterProfile,
      ?jobState:CabinetryCncJobState):Null<NestingResult>
    return jobState != null ? jobState.nestingFor(plan, profile)
      : BuildingMillwork.analyzeForCnc(plan, profile).nesting;

  static function findSheet(plan:Plan, sheetNumber:Int, ?profile:RouterProfile,
      ?jobState:CabinetryCncJobState):Null<NestedSheet> {
    final resolvedProfile = profile ?? activeProfile(jobState);
    final nesting = resolveNesting(plan, resolvedProfile, jobState);
    if (nesting == null || nesting.sheets.length == 0) return null;
    for (sheet in nesting.sheets) {
      if (sheet.sheetIndex == sheetNumber) return sheet;
    }
    return sheetNumber >= 1 && sheetNumber <= nesting.sheets.length ? nesting.sheets[sheetNumber - 1] : null;
  }

  static function resolveMillworkUri(ctx:MillworkSourceContext, uri:String):Null<StockSimulationSession> {
    final sheetNumber = parseSheetIndex(uri);
    final plan = ctx.planProvider();
    if (sheetNumber == null || plan == null) return null;
    final jobState = ctx.jobStateProvider();
    final profile = activeProfile(jobState);
    final sheet = findSheet(plan, sheetNumber, profile, jobState);
    if (sheet == null) return null;
    return switch verifySheet(sheet, profile) {
      case Ok(built): built.session;
      case Err(reason):
        println('Warning: could not rebuild $uri: $reason');
        null;
    };
  }

  static function millworkProperties(stockScene:SceneEditSurface, id:String, source:String,
      prefix:String, ctx:MillworkSourceContext):Array<PropertyDescriptor> {
    final currentSheet = parseSheetIndex(source);
    final plan = ctx.planProvider();
    if (currentSheet == null || plan == null) return [];
    final jobState = ctx.jobStateProvider();
    final nesting = resolveNesting(plan, activeProfile(jobState), jobState);
    if (nesting == null || nesting.sheets.length == 0) return [];
    final sheetCount = nesting.sheets.length;
    final opts = PropertyDescriptorOptions {
      category = "Simulation",
      recordHistory = false,
      minimum = 1,
      maximum = sheetCount,
      step = 1
    };
    opts.validator = (_, value) -> switch value {
      case PropertyValue.Int(n) if (n >= 1 && n <= sheetCount): null;
      default: 'Millwork sheet must be between 1 and $sheetCount';
    };
    final sheetDescriptor = PropertyDescriptor(prefix + "millwork-sheet", "Millwork sheet",
      haxeon.ui.properties.PropertyValue.PropertyType.Int, () -> {
        final liveSource = StockSimulationKind.sourceOf(stockScene.sceneObject(id)?.extensions);
        final liveSheet = liveSource == null ? null : parseSheetIndex(liveSource);
        return PropertyValue.Int(liveSheet ?? currentSheet);
      }, (_, value) -> switch value {
      case PropertyValue.Int(nextSheet):
        switchToSheet(stockScene, id, ctx, nextSheet);
      default:
        throw 'Millwork sheet must be between 1 and $sheetCount';
    }, opts);

    final holdDownOpts = PropertyDescriptorOptions {
      category = "Simulation",
      recordHistory = false
    };
    holdDownOpts.options = [
      PropertyOption(CncHoldDownMode.Tabs.rawValue, "Tabs"),
      PropertyOption(CncHoldDownMode.OnionSkin.rawValue, "Vacuum onion-skin")
    ];
    holdDownOpts.validator = (_, value) -> switch value {
      case PropertyValue.Enum(raw):
        switch CncHoldDownMode.fromRaw(raw) {
          case Tabs | OnionSkin: null;
          default: 'Hold-down must be "tabs" or "onion-skin"';
        };
      default: 'Hold-down must be "tabs" or "onion-skin"';
    };
    final holdDownDescriptor = PropertyDescriptor(prefix + "millwork-hold-down", "Hold-down",
      haxeon.ui.properties.PropertyValue.PropertyType.Enum,
      () -> PropertyValue.Enum((ctx.jobStateProvider()?.holdDownMode ?? CncHoldDownMode.Tabs).rawValue),
      (_, value) -> switch value {
        case PropertyValue.Enum(raw):
          final parsed = CncHoldDownMode.fromRaw(raw);
          if (parsed != CncHoldDownMode.Tabs && parsed != CncHoldDownMode.OnionSkin)
            throw 'Hold-down must be "tabs" or "onion-skin"';
          final state = ctx.jobStateProvider();
          if (state != null && parsed != null) state.holdDownMode = parsed;
          rebuildActiveSheet(stockScene, id, ctx, currentSheet);
        default:
          throw 'Hold-down must be "tabs" or "onion-skin"';
      }, holdDownOpts);
    return [sheetDescriptor, holdDownDescriptor];
  }

  static function switchToSheet(stockScene:SceneEditSurface, id:String, ctx:MillworkSourceContext,
      sheetNumber:Int):Void {
    final plan = ctx.planProvider();
    if (plan == null) throw "No active building plan for millwork sheet";
    final jobState = ctx.jobStateProvider();
    final profile = activeProfile(jobState);
    final sheet = findSheet(plan, sheetNumber, profile, jobState);
    if (sheet == null) throw 'Millwork sheet $sheetNumber is not available';
    final built = switch verifySheet(sheet, profile) {
      case Ok(value): value;
      case Err(reason): throw 'Could not build millwork sheet $sheetNumber: $reason';
    };
    final uri = sheetUri(sheet.sheetIndex);
    final size = {
      width: built.session.width,
      height: built.session.height,
      depth: built.session.depth
    };
    final label = sheetLabel(sheet);
    final store = stockScene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    store.offer(uri, built.session);
    defer store.withdraw(uri);
    _ = StockSimulationKind.setStockSimulationSource(stockScene, id, uri, size, label);
  }

  static function rebuildActiveSheet(stockScene:SceneEditSurface, id:String, ctx:MillworkSourceContext,
      fallbackSheet:Int):Void {
    final plan = ctx.planProvider();
    if (plan == null) throw "No active building plan for millwork sheet";
    final liveSource = StockSimulationKind.sourceOf(stockScene.sceneObject(id)?.extensions);
    final sheetNumber = (liveSource == null ? null : parseSheetIndex(liveSource)) ?? fallbackSheet;
    final jobState = ctx.jobStateProvider();
    final profile = activeProfile(jobState);
    final sheet = findSheet(plan, sheetNumber, profile, jobState);
    if (sheet == null) throw 'Millwork sheet $sheetNumber is not available';
    final built = switch verifySheet(sheet, profile) {
      case Ok(value): value;
      case Err(reason): throw 'Could not rebuild millwork sheet $sheetNumber: $reason';
    };
    StockSimulationRenderContributor.attach(stockScene, id, built.session);
  }

  /**
   * Analyze millwork for `plan`, generate CNC router programs, and build + verify a live
   * `StockSimulationSession` (with target panel mesh for deviation/gouge checks) for `sheetIndex`.
   * Caller owns and must dispose the returned `session`.
   */
  public static function buildFirstSheetPreview(plan:Plan, sheetIndex:Int = 0,
      ?profile:RouterProfile, ?spacing:Float):Result<{
        check:CabinetryCncSheetCheck,
        session:StockSimulationSession
      }, String> {
    final resolvedProfile = profile ?? defaultProfile();
    final nesting = BuildingMillwork.analyzeForCnc(plan, resolvedProfile).nesting;
    if (nesting == null || nesting.sheets.length == 0)
      return Err("No nested millwork sheets found in this building");
    if (sheetIndex < 0 || sheetIndex >= nesting.sheets.length)
      return Err('Sheet index $sheetIndex out of range (0..${nesting.sheets.length - 1})');
    return verifySheet(nesting.sheets[sheetIndex], resolvedProfile, spacing);
  }

  /**
   * Analyze millwork for `plan`, 3D-verify every nested sheet via `materia.stock`, and keep the
   * live `StockSimulationSession` for `previewIndex` (defaulting to Sheet 1) ready for 3D display.
   * Caller owns and must dispose the returned `session`.
   */
  public static function buildPreviewAndVerifyAll(plan:Plan, previewIndex:Int = 0,
      ?profile:RouterProfile, ?spacing:Float):Result<CabinetryCncPreviewResult, String> {
    final resolvedProfile = profile ?? defaultProfile();
    final sheets = try snapshotSheets(plan, previewIndex, resolvedProfile);
    return verifySheets(sheets, CabinetryCncVerifyOptions(previewIndex:, profile: resolvedProfile, spacing:));
  }

  /**
   * Snapshots pure-data nested sheets from `plan` on the calling thread (avoiding cross-thread
   * reads of `Plan`'s lazy caches), runs full multi-sheet CNC generation and 3D StockKit
   * verification on a `"millwork-cnc"` worker thread, and delivers the result on `scheduler`.
   * Caller owns and must dispose any returned `session`.
   */
  public static function verifyAsync(scheduler:Scheduler, plan:Plan,
      escaping done:(Result<CabinetryCncPreviewResult, String>) -> Void,
      ?options:CabinetryCncVerifyOptions):Void {
    final resolved = options ?? CabinetryCncVerifyOptions();
    final profile = resolved.profile ?? defaultProfile();
    final effectiveOptions = CabinetryCncVerifyOptions(previewIndex: resolved.previewIndex, profile:,
      spacing: resolved.spacing);
    dispatchSheetsAsync(scheduler, snapshotSheets(plan, resolved.previewIndex, profile), effectiveOptions, null, done);
  }

  /**
   * Guarded async verification bound to `jobState`: rejects overlapping runs while `jobState.running`,
   * cooperatively cancels between sheets on `invalidate()` / `dispose()`, and automatically disposes
   * any finished `StockSimulationSession` if `jobState` became stale/disposed or `callbacks.stillValid()`
   * is `false` on delivery. Falls back to synchronous execution when `scheduler` is `null`.
   *
   * Returns `true` when a new job was started, or `false` if one is already running or disposed.
   */
  public static function verifyWithGuard(scheduler:Null<Scheduler>, jobState:CabinetryCncJobState, plan:Plan,
      callbacks:CabinetryCncGuardCallbacks, ?options:CabinetryCncVerifyOptions):Bool {
    final started = jobState.tryBegin();
    if (started == null) return false;
    final expectedGen = started.generation;
    final cancel = started.cancel;
    final resolved = options ?? CabinetryCncVerifyOptions();
    final profile = resolved.profile ?? jobState.profile();
    final effectiveOptions = CabinetryCncVerifyOptions(previewIndex: resolved.previewIndex, profile:,
      spacing: resolved.spacing);
    final snapshotted = snapshotSheets(plan, resolved.previewIndex, profile, jobState);

    function deliver(result:Result<CabinetryCncPreviewResult, String>):Void {
      final current = jobState.finish(expectedGen);
      if (!current || !callbacks.stillValid()) {
        final hadSession = switch result {
          case Ok(preview):
            preview.session.dispose();
            true;
          case Err(_):
            false;
        };
        final onStale = callbacks.onStaleDisposed;
        if (onStale != null) onStale(hadSession);
        return;
      }
      callbacks.onComplete(result);
    }

    if (scheduler == null) {
      deliver(switch snapshotted {
        case Ok(sheets): verifySheets(sheets, effectiveOptions, cancel);
        case Err(reason): Err(reason);
      });
    } else {
      dispatchSheetsAsync(scheduler, snapshotted, effectiveOptions, cancel, deliver);
    }
    return true;
  }

  static function dispatchSheetsAsync(scheduler:Scheduler, snapshotted:Result<Array<NestedSheet>, String>,
      options:CabinetryCncVerifyOptions, cancelled:Null<Guarded<Bool>>,
      escaping done:(Result<CabinetryCncPreviewResult, String>) -> Void):Void {
    final sheets = switch snapshotted {
      case Ok(list): list;
      case Err(reason):
        scheduler.schedule(() -> done(Err(reason)));
        return;
    };
    _ = Future.offThread(_ -> verifySheets(sheets, options, cancelled), scheduler, null, "millwork-cnc")
      .onComplete(outcome -> done(switch outcome {
        case Success(Ok(result)): result;
        case Success(Err(error)): Err(error.message);
        case Failed(error): Err(error.message);
        case Cancelled | Stopped: Err("Millwork CNC verification cancelled");
      }));
  }

  static function snapshotSheets(plan:Plan, previewIndex:Int,
      ?profile:RouterProfile, ?jobState:CabinetryCncJobState):Result<Array<NestedSheet>, String> {
    final resolvedProfile = profile ?? defaultProfile();
    final nesting = resolveNesting(plan, resolvedProfile, jobState);
    if (nesting == null || nesting.sheets.length == 0)
      return Err("No nested millwork sheets found in this building");
    if (previewIndex < 0 || previewIndex >= nesting.sheets.length)
      return Err('Sheet index $previewIndex out of range (0..${nesting.sheets.length - 1})');
    return Ok(nesting.sheets);
  }

  static function verifySheets(sheets:Array<NestedSheet>, options:CabinetryCncVerifyOptions,
      ?cancelled:Guarded<Bool>):Result<CabinetryCncPreviewResult, String> {
    if (sheets.length == 0) return Err("No nested millwork sheets found in this building");
    final previewIndex = options.previewIndex;
    if (previewIndex < 0 || previewIndex >= sheets.length)
      return Err('Sheet index $previewIndex out of range (0..${sheets.length - 1})');

    final checks:Array<CabinetryCncSheetCheck> = [];
    var previewCheck:Null<CabinetryCncSheetCheck> = null;
    var previewSession:Null<StockSimulationSession> = null;
    defer previewSession?.dispose();

    for (i in 0...sheets.length) {
      if (cancelled != null && cancelled.with(flag -> flag))
        return Err("Millwork CNC verification cancelled");
      final built = try verifySheet(sheets[i], options.profile, options.spacing);
      checks.push(built.check);
      if (i == previewIndex) {
        previewCheck = built.check;
        previewSession = built.session;
      } else {
        built.session.dispose();
      }
    }

    final keptCheck = previewCheck;
    final keptSession = previewSession;
    if (keptCheck == null || keptSession == null)
      return Err("Internal error: preview sheet was not built");
    previewSession = null;

    final summary = formatMultiSheetSummary(checks, keptCheck);
    return Ok({
      checks: checks,
      previewCheck: keptCheck,
      session: keptSession,
      summary: summary
    });
  }

  static function verifySheet(sheet:NestedSheet, ?profile:RouterProfile, ?spacing:Float):Result<{
    check:CabinetryCncSheetCheck,
    session:StockSimulationSession
  }, String> {
    final resolvedProfile = profile ?? defaultProfile();
    final prog = PanelCnc.generateSheet(sheet, resolvedProfile);
    final targetMesh = PanelTargetMesh.build(sheet, resolvedProfile);
    final session = try StockSimulationSession.fromToolpathProgram(prog.program, spacing, {
      positions: targetMesh.positions,
      indices: targetMesh.indices
    });
    final verification = session.verify();
    final status = verification.passed ? "PASS" : "CHECK";
    final s = prog.summary;
    final features = '${s.panelCount} panels, ${s.cutoutCount} cutouts'
      + (s.dadoCount > 0 ? ', ${s.dadoCount} dados' : "")
      + (s.drillCount > 0 ? ', ${s.drillCount} drills' : "")
      + (s.hingeBoreCount > 0 ? ', ${s.hingeBoreCount} hinge cups' : "");
    final summary = 'Millwork CNC Sheet ${sheet.sheetIndex} (${sheet.material} ${sheet.thicknessMm}mm): '
      + '$features, ${verification.moveCount} moves, ${verification.rapidContacts} rapid contacts, '
      + '${verification.collisions} collisions, ${Numbers.fixed(verification.deepestGougeMm, 3)} mm max gouge — $status';
    return Ok({
      check: CabinetryCncSheetCheck(sheet, prog, verification, summary),
      session: session
    });
  }

  static function formatMultiSheetSummary(checks:Array<CabinetryCncSheetCheck>,
      previewCheck:CabinetryCncSheetCheck):String {
    if (checks.length == 1) return checks[0].summary;
    var passedCount = 0;
    var totalPanels = 0;
    var totalCutouts = 0;
    var totalDados = 0;
    var totalDrills = 0;
    var totalHinges = 0;
    var totalMoves = 0;
    var totalRapidContacts = 0;
    var totalCollisions = 0;
    var maxGougeMm = 0.0;
    for (check in checks) {
      if (check.verification.passed) passedCount++;
      totalPanels += check.program.summary.panelCount;
      totalCutouts += check.program.summary.cutoutCount;
      totalDados += check.program.summary.dadoCount;
      totalDrills += check.program.summary.drillCount;
      totalHinges += check.program.summary.hingeBoreCount;
      totalMoves += check.verification.moveCount;
      totalRapidContacts += check.verification.rapidContacts;
      totalCollisions += check.verification.collisions;
      if (check.verification.deepestGougeMm > maxGougeMm) maxGougeMm = check.verification.deepestGougeMm;
    }
    final status = passedCount == checks.length ? "PASS" : "CHECK";
    final features = '$totalPanels panels, $totalCutouts cutouts'
      + (totalDados > 0 ? ', $totalDados dados' : "")
      + (totalDrills > 0 ? ', $totalDrills drills' : "")
      + (totalHinges > 0 ? ', $totalHinges hinge cups' : "");
    final lines:Array<String> = [
      'Millwork CNC (${checks.length} sheets, previewing Sheet ${previewCheck.sheet.sheetIndex}): '
        + '$passedCount/${checks.length} passed, $features, '
        + '$totalMoves moves, $totalRapidContacts rapid contacts, $totalCollisions collisions, '
        + '${Numbers.fixed(maxGougeMm, 3)} mm max gouge — $status'
    ];
    for (check in checks) lines.push("  " + check.summary);
    return lines.join("\n");
  }
}

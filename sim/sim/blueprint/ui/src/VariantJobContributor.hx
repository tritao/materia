package materia.sim.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import materia.sim.blueprint.ui.ProjectVariantModel.JobInspectorCard;

/** A shop-floor CAM or robot program posted from an attached job. */
typedef VariantCamProgram = {
  final kind:String;
  final format:String;
  final extension:String;
  final programText:String;
  final lineCount:Int;
  final estimatedCycleTimeSec:Float;
}

/**
 * Tells the variant panel about the job documents of one domain, so that the assembly editor names no process job
 * type. A domain kit adds one with `VariantJobContributors.add` when the host is initialized.
 */
interface VariantJobContributor {
  /** The card of the job attached as `record`, or null when the record is not one of this contributor's. */
  public function describe(record:AttachedDocumentRecord, projectDir:Null<String>):Null<JobInspectorCard>;

  /** Whether `post` can make a program of `payload`. */
  public function canPost(payload:ExtensionCapability):Bool;

  /** Posts `payload`, which `canPost` accepted, in `format` or in the job's default format. */
  public function post(payload:ExtensionCapability, format:Null<String>):Result<VariantCamProgram, String>;
}

/** The job contributors of one host, in the order they were added. */
class VariantJobContributors {
  static final KEY = ExtensionKey<VariantJobContributors>("assembly.variant-jobs",
    raw -> raw as? VariantJobContributors);

  final all:Array<VariantJobContributor> = [];

  function new() {}

  public static function add(host:WorkbenchHost, contributor:VariantJobContributor):Void
    host.extensions.getOrCreate(KEY, () -> VariantJobContributors()).all.push(contributor);

  public static function of(host:WorkbenchHost):Array<VariantJobContributor> {
    final registered = host.extensions.get(KEY);
    return registered == null ? [] : registered.all.copy();
  }
}

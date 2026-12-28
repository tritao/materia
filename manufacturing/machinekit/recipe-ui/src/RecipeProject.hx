package machinekit.recipe.ui;

import app.core.project.ProjectEditCoordinator;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditorDocument;
import machinekit.authoring.AssemblyView;
import machinekit.authoring.MotorMountEdit;
import machinekit.authoring.RecipeDocument;
import machinekit.component.Bom;
import machinekit.component.BomItem;
import machinekit.document.MachineKitDocuments;
import projectkit.authoring.ProjectFiles.LinkedDocument;

/** Opt-in host for one HXON recipe project. History retains only authoring snapshots. */
class RecipeProject implements std.Disposable {
  /** Document session extension slot key storing the active mechanical recipe project session. */
  public static final DOC_KEY = ExtensionKey<RecipeProject>("recipe.mechanical-project",
    raw -> raw as? RecipeProject);

  public final document:EditorDocument;
  public private(set) var current:RecipeProjection;
  final edits:ProjectEditCoordinator;
  final validate:Null<(RecipeProjection) -> Result<Void, String>>;
  var installing = false;

  public function new(id:String, initial:RecipeDocument, ?validate:(RecipeProjection) -> Result<Void, String>,
      maxHistoryBytes:Int = 0) {
    document = EditorDocument(id, EditHistory(0, maxHistoryBytes));
    edits = ProjectEditCoordinator(document);
    this.validate = validate;
    current = RecipeProjection.prepare(initial, validate);
  }

  /** Change a linked part's parent without moving it in world space. */
  public function reparentPlacement(base:RecipeDocument, id:String, parent:Null<String>):Result<Bool, String> {
    if (current.isClosed() || current.source != base) return Err("Stale placement");
    if (!base.canReparentPlacement(id)) return Err("Placement is constrained or expression-driven");
    if (base.placementParent(id) == parent) return Ok(false);
    if (parent != null && (base.document.byId(parent)?.kind != "linkedPart"
      || machinekit.authoring.LinkedPartSuppression.suppressed(base, parent))) {
      return Err("Invalid placement parent");
    }
    final world = current.placementPose(id);
    final local = parent == null ? world : current.placementPose(parent).inverse().compose(world);
    return apply(base, base.reparentPlacement(id, parent, local));
  }

  /** Files behind the linked variants of `item`. History only needs their paths to detect a save. */
  public static function layerFiles(item:LinkedDocument):Array<String> {
    final files:Array<String> = [];
    for (variant in item.partLayers) {
      for (layer in variant.layers) {
        if (!files.contains(layer.path)) files.push(layer.path);
      }
    }
    return files;
  }

  /** A link change brings its variant paths with it, including on undo and redo. */
  public var variantFiles:Array<String> = [];

  public function apply(base:RecipeDocument, proposal:Result<RecipeDocument, String>,
      ?nextFiles:Array<String>):Result<Bool, String> {
    if (installing || current.isClosed()) return Err("Recipe project unavailable");
    if (current.source != base) return Err("Stale recipe edit");
    final next = try proposal;
    if (!next.binding.derivesFrom(base.binding)) return Err("Recipe contract changed");
    if (next.document.source == base.document.source) return Ok(false);
    try {
      final previousFiles = nextFiles == null ? null : variantFiles;
      if (!edits.apply("Edit component", () -> install(base, next, nextFiles), () -> install(next, base, previousFiles),
        base.document.source.byteLength() + next.document.source.byteLength())) {
        return Err("Project history rejected the edit");
      }
      return Ok(true);
    } catch (error:Exception) {
      return Err('${error}');
    }
  }

  // Throw before the coordinator moves the history cursor if regeneration fails.
  function install(expected:RecipeDocument, next:RecipeDocument, files:Null<Array<String>>):Void {
    if (installing || current.isClosed() || current.source != expected)
      throw Exception("Invalid recipe history state");
    installing = true;
    defer installing = false;
    final previous = current;
    current = RecipeProjection.prepare(next, validate);
    if (files != null) variantFiles = files;
    previous.dispose();
  }

  public function close():Void {
    if (installing) throw Exception("Cannot close while regenerating a recipe");
    if (current.isClosed()) return;
    document.clearHistory();
    current.dispose();
  }

  public function dispose():Void close();
}

/** Borrowed read-only view, valid until the next successful edit or close. */
class RecipeProjection {
  /** ProjectKit view of this revision. Null for a components-only document. */
  public final assembly:Null<AssemblyView>;
  final instances:Map<String, InstanceElement> = [];
  final bom:Bom;

  // Only the active projection owns the seat queries. Undo retains source documents.
  var mounts:Null<MotorMountEdit>;
  internal function motorMounts():MotorMountEdit {
    if (mounts == null) mounts = MotorMountEdit(source);
    return mounts;
  }

  function new(public final source:RecipeDocument, final cad:Document, assembly:Null<AssemblyView>) {
    this.assembly = assembly;
    for (instance in cad.allElements()) {
      if (instance is InstanceElement) {
        final property = instance.property(RecipeDocument.occurrenceProperty)
          ?? throw Exception("Missing occurrence");
        final id = property.value.asString();
        if (instances.exists(id)) throw Exception("Duplicate occurrence " + id);
        instances.set(id, instance);
      }
    }
    bom = MachineKitDocuments.bom(cad);
    bom.lines(); // Validate included purchase owners before publication.
  }

  internal static function prepare(source:RecipeDocument,
      validate:Null<(RecipeProjection) -> Result<Void, String>>):RecipeProjection {
    final built = switch source.projectAssembly() {
      case Ok(value): value;
      case Err(reason): throw Exception(reason);
    };
    final cad = built.cad;
    try {
      final view = RecipeProjection(source, cad, built.assembly);
      if (validate != null) {
        if (validate(view) is Err(reason)) throw Exception(reason);
      }
      return view;
    } catch (error:Exception) {
      cad.close();
      throw error;
    }
  }

  function instance(id:String):InstanceElement {
    if (isClosed()) throw Exception("Recipe projection closed");
    return instances.get(id) ?? throw Exception("Unknown occurrence " + id);
  }

  /** The borrowed CAD instance of an occurrence in `assembly`, valid as long as this revision. Do not edit it. */
  public function occurrenceInstance(path:String):InstanceElement {
    final published = assembly ?? throw Exception("No assembly view");
    return instance(published.occurrence(path).occurrenceId);
  }

  /**
   * The ID of the recipe occurrence shown as scene object `sceneId`, or null. A generated ID such as `f2/1`
   * names no source block.
   */
  public function memberOf(sceneId:String):Null<String> {
    final prefix = RecipeScene.objectId("");
    if (sceneId == null || !sceneId.startsWith(prefix)) return null;
    final id = sceneId.removePrefix(prefix);
    return instances.exists(id) ? id : null;
  }

  internal function shape(id:String):cadkit.Shape return instance(id).shape();
  public function cylinder(sceneId:String, index:Int):machinekit.authoring.CoaxialMate.CylinderPick {
    final id = memberOf(sceneId) ?? throw Exception("Pick an assembly occurrence");
    if (id.contains("/")) throw Exception("Pattern copies and nested parts cannot be mated");
    return machinekit.authoring.CoaxialMate.capture(id, shape(id), index);
  }

  final travel:Map<String, Null<Array<Float>>> = [];

  /** A projection is immutable. Resolve the parent axis only once per occurrence and revision. */
  public function travelVector(id:String):Null<Array<Float>> {
    if (!travel.exists(id)) {
      final mate = source.coaxialMates().find(candidate -> candidate.child == id);
      if (mate == null) {
        travel.set(id, null);
      }
      else {
        final v = mate.travelVector(shape(mate.parent));
        travel.set(id, [v.x, v.y, v.z]);
      }
    }
    return travel.get(id);
  }

  public function placementPose(id:String):Placement return cad.worldPlacement(instance(id));
  public function placementOrigin(id:String):Array<Float> {
    final origin = placementPose(id).location.plane.origin;
    return [origin.x, origin.y, origin.z];
  }
  public function volume(id:String):Float return instance(id).shape().volume();
  public function connector(id:String, name:String):Placement return instance(id).connector(name);
  public function lines():Array<BomItem> return bom.lines();
  public function isClosed():Bool return cad.isClosed();
  internal function dispose():Void {
    mounts = null;
    cad.close();
  }
}

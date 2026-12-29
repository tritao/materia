package app.core.workbench;

/** What an open document is being worked on as; it decides which workbenches apply. */
enum abstract WorkbenchDomain(String) to String {
  var Cad = "cad";
  var Sketch = "sketch";
  var Assembly = "assembly";
  /** Cutting, printing and forming parts on machines. */
  var Machining = "machining";
  var Architecture = "architecture";
  var Simulation = "simulation";
  /** For a workbench: every document. For a query: every workbench. */
  var All = "all";

  inline function new(value:String) this = value;

  /** Declares a domain owned by an external extension without modifying `app-core`. */
  public static function custom(id:String):WorkbenchDomain {
    if (id.trim() == "") throw Exception("Workbench domain id must be non-empty");
    return WorkbenchDomain(id);
  }
}

/** What a workbench is, readable without building any of its interface. */
struct WorkbenchDescriptor {
  /** Unique within a registry. */
  public final id:String;
  public final title:String;
  public final domain:WorkbenchDomain;
  public final description:String;
  public final defaultEnabled:Bool;
  /** The commands the workbench is about, as registered in the editor's command registry. */
  public final commandIds:Array<String>;
  /** The kinds of document it serves besides those of its own domain. */
  public final documents:Array<WorkbenchDomain> = [];

  public function matches(kind:WorkbenchDomain):Bool
    return domain == All || kind == All || domain == kind || documents.contains(kind);
}

/** Marker for a document-scoped session that owns document-local workbenches (e.g. a building session). */
interface WorkbenchDocumentOwner {}

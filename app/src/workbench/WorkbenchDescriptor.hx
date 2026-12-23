package app.workbench;

/** What an open document is being worked on as; it decides which workbenches apply. */
enum WorkbenchDomain {
  Cad;
  Sketch;
  Assembly;
  Architecture;
  Simulation;
  /** For a workbench: every document. For a query: every workbench. */
  All;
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

  public function matches(kind:WorkbenchDomain):Bool return domain == All || kind == All || domain == kind;
}

package materia.component;

enum abstract ComponentSeverity(String) to String {
  var Error = "error";
  var Warning = "warning";
}

/** An empty ID denotes a document-wide finding. Offsets are source bytes. */
struct ComponentDiagnostic {
  public final code:String;
  public final id:String;
  public final message:String;
  public final severity:ComponentSeverity = Error;
  public final offset:Null<Int> = null;

  public function describe():String return (id == "" ? "" : '#$id ') + '[$code] $message';
}

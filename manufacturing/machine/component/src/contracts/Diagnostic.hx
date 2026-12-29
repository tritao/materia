package materia.machine.contracts;

enum abstract DiagnosticSeverity(String) to String {
  var Error = "error";
  var Warning = "warning";
}

typedef Diagnostic = {
  var severity:DiagnosticSeverity;
  var code:String;
  var subject:String;
  var message:String;
}

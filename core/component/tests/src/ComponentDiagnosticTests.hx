import materia.component.ComponentDiagnostic;
import std.test.Expect;

@:test function diagnosticScopeAndSeverity():Void {
  final occurrence = ComponentDiagnostic("test.error", "a3", "Invalid field");
  Expect.that(occurrence.severity == Error && occurrence.offset == null);
  Expect.equal(occurrence.describe(), "#a3 [test.error] Invalid field");
  final document = ComponentDiagnostic("test.warning", "", "Review source", Warning, 0);
  Expect.that(document.severity == Warning && document.offset == 0);
  Expect.equal(document.describe(), "[test.warning] Review source");
}

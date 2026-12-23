import componentkit.ComponentDiagnostic;
import std.test.Expect;

@:test function diagnosticScopeAndSeverity():Void {
  final occurrence = new ComponentDiagnostic("test.error", "a3", "Invalid field");
  Expect.that(occurrence.severity == Error && occurrence.offset == null);
  Expect.equal(occurrence.describe(), "#a3 [test.error] Invalid field");
  final document = new ComponentDiagnostic("test.warning", "", "Review source", Warning, 0);
  Expect.that(document.severity == Warning && document.offset == 0);
  Expect.equal(document.describe(), "[test.warning] Review source");
}

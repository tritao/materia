package materialkit.sheetmetal;

/** A sheet failure names the rule and the geometry that failed it. */
class SheetDiagnosis extends Exception {
  public final code:String;
  public final elements:Array<String>;

  public function new(code:String, message:String, ?elements:Array<String>) {
    this.code = code;
    this.elements = elements == null ? [] : elements.copy();
    super(message);
  }

  override public function toString():String {
    return code + ": " + message + (elements.length == 0 ? "" : " [" + elements.join(", ") + "]");
  }
}

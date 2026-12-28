package app.session;

/** A running editor that its embedder pumps: `tick` until it returns false, then `close`. */
class EditorSession {
  var closed = false;

  public function new(final step:() -> Bool, final stop:() -> Void) {}

  public function tick():Bool return !closed && step();

  public function close():Int {
    if (!closed) {
      closed = true;
      stop();
    }
    return 0;
  }
}

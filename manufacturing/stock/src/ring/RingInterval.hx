package materia.stock.ring;

/** Sorted material arc [lo,hi] in [0,2*pi]. Artificial seam boundaries are not surfaces.
    Each real exposed endpoint retains its gash and pass; -1 means original stock. */
class RingInterval {
  public function new(public final lo:Float, public final hi:Float, public final loGash:Int, public final loPass:Int,
      public final hiGash:Int, public final hiPass:Int) {}
}

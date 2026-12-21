package machinekit.fluid;

/**
 * A cylinder held at regulated pressure to carry part of an axis's weight: the constant force its air puts on the
 * guided member, which no controller switches. `liftConnector`'s +Y is the direction it pulls (or pushes) that member.
 */
interface CounterbalanceSpec {
  /** Area the air acts on, mm². */
  function liftAreaMm2():Float;
  /** The consumer port its air comes in by. */
  function airPort():String;
  function liftConnector():String;
}

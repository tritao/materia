package materia.machine.sim.runtime;

import materia.robot.device.DeviceBinding;
import materia.robot.simulation.VirtualHeaters.HeaterExtruder;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** What a print job asks of the printer's virtual device: its link, its extruder's motor and its heaters. */
class PrintDevice {
  /**
   * The printer's link to its controller: the board's native USB (full speed, 12 Mbit/s), not a plain UART. A sliced
   * curve plans to thousands of segments a second (see AM5b) and each carries a polynomial per motor, which the
   * endpoint's link qualification refuses to refill in time at the welding device's 3 Mbaud or a UART's 921600.
   */
  public static inline final LINK_BAUD = 12000000;
  /**
    The device actuator that drives the extruder joint `joint`, and which way its steps count as it pushes filament: the
    motor may turn either way (the printer's turns backwards, through one gear mesh).
   **/
  public static function extruderOnDevice(binding:DeviceBinding,
      joint:String):HeaterExtruder {
    for (channel in binding.channels) {
      if (binding.model.joints[channel.jointIndex].id
        == joint) {
        return HeaterExtruder.onChannel(channel.channel,
          channel.ratio);
      }
    }
    throw 'The printer\'s extruder joint "$joint" has no motor on the device';
  }

  /** The virtual heaters a job asks for, with the extruder's motor on the device as `extruder` says. */
  public static function heaterSetups(job:SceneArtifactPrinting,
      extruder:HeaterExtruder):Array<HeaterSetup> {
    final result:Array<HeaterSetup> = [];
    for (heater in job.heaters) {
      final setup = HeaterSetup(heater.name,
        heater.sensor,
        heater.slot,
        heater.target,
        {
          r0Ohm: heater.r0Ohm,
          t0Celsius: heater.t0Celsius,
          beta: heater.beta,
          pullupOhm: heater.pullupOhm,
          vRef: heater.vRef,
          kp: heater.kp,
          ki: heater.ki,
          kd: heater.kd,
          maxDuty: heater.maxDuty,
          maxTemperature: heater.maxTemperature,
          bandCelsius: heater.bandCelsius,
          pidRangeCelsius: heater.pidRangeCelsius,
          gainWindowSeconds: heater.gainWindowSeconds,
          gainMinCelsius: heater.gainMinCelsius,
          hysteresisCelsius: heater.hysteresisCelsius,
          hysteresisWindowSeconds: heater.hysteresisWindowSeconds,
          heatCapacity: heater.heatCapacity,
          power: heater.power,
          loss: heater.loss,
          fanLoss: heater.fanLoss,
          ambient: heater.ambient
        });
      setup.fanChannel = heater.fan;
      if (heater.feedsExtruder) {
        setup.extruder = extruder;
        setup.minExtrusionTemperature = job.minExtrusionTemperature;
      }
      result.push(setup);
    }
    return result;
  }
}

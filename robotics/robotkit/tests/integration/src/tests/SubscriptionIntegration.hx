package tests;

import haxeon.platform.app.Runtime;
import robotkit.client.RobotClient;

/** Two observers request different RKF1 families from one real robotd. */
class SubscriptionIntegration {
  public static function run(host:String, port:Int):Void {
    var runtime = Runtime.start();
    var numeric = new RobotClient("numeric-only", "observer", IntegrationCredentials.observer());
    numeric.subscribeCamera = false;
    var images = new RobotClient("camera-reader", "observer", IntegrationCredentials.observer());
    images.subscribeCamera = true;
    var numericFrames = 0;
    var numericCameras = 0;
    var imageCameras = 0;
    numeric.sensorListener = _ -> numericFrames++;
    numeric.cameraListener = _ -> numericCameras++;
    images.cameraListener = _ -> imageCameras++;
    var failure:Null<Exception> = null;
    try {
      numeric.connectWithEvents(host, port, runtime.events);
      images.connectWithEvents(host, port, runtime.events);
      var deadline = std.time.Clock.unixTime() + 5.0;
      while (std.time.Clock.unixTime() < deadline && (numericFrames == 0 || imageCameras == 0)) {
        numeric.poll();
        images.poll();
        numeric.wait(0.01);
        images.wait(0.01);
      }
      // Continue polling so an incorrectly delivered camera frame cannot hide
      // behind the first numeric frame.
      var settle = std.time.Clock.unixTime() + 0.2;
      while (std.time.Clock.unixTime() < settle) {
        numeric.poll();
        images.poll();
        numeric.wait(0.01);
      }
      if (numericFrames == 0 || imageCameras == 0 || numericCameras
        != 0) {
        throw 'RKF1 subscription filtering failed: numeric=$numericFrames camera=$imageCameras filtered=$numericCameras';
      }
      var welcome = numeric.welcome;
      if (welcome == null || !welcome.capabilities.contains("essential") || !welcome.capabilities.contains("sensor")
        || !welcome.capabilities.contains("camera")) {
        throw "RKF1 Welcome stream capabilities are incomplete";
      }
      println("robotd subscriptions filtered camera per observer and reported capabilities");
    } catch (error:Exception) failure = error;
    images.close();
    numeric.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }
}

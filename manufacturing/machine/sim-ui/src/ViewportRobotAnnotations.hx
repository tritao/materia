package materia.machine.sim.ui;

import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.robot.core.SensorFrame;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.model.JointType;
import materia.robot.model.Sensor;
import materia.spatial.Transform3;

/** World-space pose visual for a robot link or body. */
typedef ViewportLinkPose = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/** Measured robot state carrying world link poses and observed sensor frames. */
typedef ViewportMeasuredRobot = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
  var sensors:Array<SensorFrame>;
  var links:Array<ViewportLinkPose>;
}

typedef ViewportSensorAnnotation = {
  var id:String;
  var kind:String;
  var linkId:String;
  var position:Array<Float>;
  var rotation:Array<Float>;

  /** Bearing of the first LiDAR ray and the angle the scan covers, in radians. */
  var startAngle:Float;
  var fieldOfView:Float;

  /** Observations are absent in design preview; never manufacture sensor data. */
  var reading:Null<SensorFrame>;
}

typedef ViewportRobotAnnotation = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
  var links:Array<ViewportLinkPose>;
  var sensors:Array<ViewportSensorAnnotation>;
}

/** Adapts measured poses or authored mounts to the same inspection renderer. */
class ViewportRobotAnnotations {
  static inline final FULL_CIRCLE = 6.283185307179586;

  /** Bearing of ray `index` of `count`, as `simulation_robot.cpp` casts it: a partial scan includes both its ends. */
  public static function rayAngle(index:Int, count:Int, startAngle:Float, fieldOfView:Float):Float {
    if (count <= 1) return startAngle;
    final covered = fieldOfView > 0.0 ? fieldOfView : FULL_CIRCLE;
    return startAngle + index * covered / (covered >= FULL_CIRCLE - 1e-9 ? count : count - 1);
  }

  public static function measured(robots:Array<ViewportMeasuredRobot>,
      ?authored:Array<ViewportRobotAnnotation>):Array<ViewportRobotAnnotation> {
    final result:Array<ViewportRobotAnnotation> = [];
    for (robot in robots) {
      final sensors:Array<ViewportSensorAnnotation> = [
        for (sensor in robot.sensors)
          {
            id: sensor.sensorId,
            kind: sensor.kind,
            linkId: sensor.linkId,
            position: sensor.mountPosition.toArray(),
            rotation: sensor.mountRotation.toArray(),
            startAngle: 0.0,
            fieldOfView: FULL_CIRCLE,
            reading: sensor
          }
      ];
      // A mount exists before its first observation; use measured link poses to
      // place configured mounts without synthesizing a measurement.
      if (authored != null) {
        for (definition in authored) {
          if (definition.id == robot.id) {
            for (sensor in definition.sensors) {
              var found = false;
              for (i in 0...sensors.length) {
                final measured = sensors[i];
                if (measured.id == sensor.id) {
                  found = true;
                  // An observation carries ranges only; the configuration says where they point.
                  sensors[i] = {
                    id: measured.id,
                    linkId: measured.linkId,
                    kind: measured.kind,
                    position: measured.position,
                    rotation: measured.rotation,
                    startAngle: sensor.startAngle,
                    fieldOfView: sensor.fieldOfView,
                    reading: measured.reading
                  };
                }
              }
              if (!found)
                sensors.push(sensor);
            }
          }
        }
      }
      result.push({
        id: robot.id,
        position: robot.position,
        rotation: robot.rotation,
        links: robot.links,
        sensors: sensors
      });
    }
    return result;
  }

  /**
   * The configured robots at their design poses. Called while preparing a frame, so a robot that cannot be posed is
   * left out rather than ending the session; `SensorConfiguration.diagnostics` says what is wrong with it.
   */
  public static function authored(configuration:SensorConfiguration,
      ?assembly:AssemblyStateRecord,
      metresPerUnit:Float = 1.0):Array<ViewportRobotAnnotation> {
    final result:Array<ViewportRobotAnnotation> = [];
    final robots = try configuration.robotModels() catch (_:Exception) [];
    for (robot in robots) {
      try {
        final model = RobotKinematics.compile(robot.model);
        final state = KinematicState(model);
        if (assembly != null) {
          for (dof in 0...model.dofCount()) {
            final joint = robot.model.joints[model.dofJoint[dof]];
            for (coordinate in assembly.jointCoordinates) {
              if (coordinate.joint == joint.id) {
                state.q[dof] = coordinate.value * (joint.type == JointType.Prismatic
                  ? metresPerUnit : 1.0);
              }
            }
          }
        }
        final base = Transform3.fromArrays(robot.position, robot.rotation);
        for (body in 0...model.bodyCount()) {
          if (model.bodyParentJoint[body] < 0)
            state.setRootPose(body, base);
        }
        final snapshot = KinematicSnapshot.of(state);
        final links:Array<ViewportLinkPose> = [for (body in 0...model.bodyCount()) {
          final pose = snapshot.bodyPose(body);
          {
            id: model.bodyIds[body], position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
          };
        }];
        result.push({
          id: robot.id,
          position: robot.position,
          rotation: robot.rotation,
          links: links,
          sensors: [
            for (sensor in robot.model.sensors)
              {
                id: sensor.id,
                kind: sensor.kind,
                linkId: sensor.frame?.link?.id ?? "",
                position: sensor.frame?.position?.copy() ?? [0.0, 0.0, 0.0],
                rotation: mountRotation(sensor),
                startAngle: sensor.startAngleRadians,
                fieldOfView: sensor.fieldOfViewRadians,
                reading: null
              }
          ]
        });
      } catch (_:Exception) {
        // Skip incomplete or invalid robot assembly definitions in viewport annotations.
      }
    }
    return result;
  }

  static function mountRotation(sensor:Sensor):Array<Float> {
    final frame = sensor.frame;
    final unit = frame == null ? null : SensorConfiguration.unitRotation(frame.rotation);
    return unit ?? [0.0, 0.0, 0.0, 1.0];
  }
}

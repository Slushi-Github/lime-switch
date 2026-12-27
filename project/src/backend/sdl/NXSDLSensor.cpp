// lime-switch: NXSDLSensor.cpp
//
// Replaces Lime's SDLSensor.cpp on Switch. Upstream only enumerates the
// console gyroscope (id 1+) and delegates the accelerometer (id 0) to the
// joystick driver, and it never opens SDL's sensor subsystem, which Lime
// only initializes on iOS and Android.
//
// The bundled SDL's Switch sensor driver (SDL_SWITCH_SensorDriver) exposes
// the console accelerometer, gyroscope and illuminance sensor as device
// sensors, and the joystick driver exposes the controller sixaxis. This
// override enumerates the console sensors, initializes the sensor subsystem
// itself, and opens a device sensor only while it is enabled, as an open
// sensor reports many times a second and would keep the frame loop awake.

#include "limeUpstream/src/backend/sdl/SDLSensor.h"
#include "limeUpstream/src/backend/sdl/SDLJoystick.h"
#include <system/Sensor.h>
#include <SDL.h>
#include <vector>


namespace lime {


	struct NXConsoleSensor {

		int deviceIndex;
		SDL_Sensor* sensor;
		SDL_SensorID instanceID;

	};


	// The console sensors, in the order SDL listed them as it started, which
	// their Lime ids follow. The accelerometer takes id 0 like upstream, the
	// gyroscopes the ids after it, and the illuminance sensor and the
	// orientation the ids after the gyroscopes, the ones the application
	// registers them under.
	static std::vector<NXConsoleSensor> accelerometers;
	static std::vector<NXConsoleSensor> gyroscopes;
	static std::vector<NXConsoleSensor> illuminanceSensors;
	static std::vector<NXConsoleSensor> orientationSensors;


	static std::vector<NXConsoleSensor>& SensorList (SDL_SensorType type) {

		switch (type) {
			case SDL_SENSOR_ACCEL: return accelerometers;
			case SDL_SENSOR_GYRO: return gyroscopes;
			case 7: return illuminanceSensors; // SDL_SENSOR_LIGHT (lime-switch extension)
			case 8: /* SDL_SENSOR_ORIENTATION (lime-switch extension) */ return orientationSensors;
			default: return gyroscopes;
		}

	}


	int SDLSensor::GetGyroscopeCount () {

		return (int)gyroscopes.size ();

	}


	void SDLSensor::Init () {

		accelerometers.clear ();
		gyroscopes.clear ();
		illuminanceSensors.clear ();
		orientationSensors.clear ();

		// Lime only asks SDL for the sensor subsystem on iOS and Android; on
		// Switch it is asked for here, before the sensors are listed
		if (!SDL_WasInit (SDL_INIT_SENSOR) && SDL_InitSubSystem (SDL_INIT_SENSOR) != 0) return;

		for (int i = 0; i < SDL_NumSensors (); i++) {

			SDL_SensorType type = SDL_SensorGetDeviceType (i);

			if (type == SDL_SENSOR_ACCEL || type == SDL_SENSOR_GYRO || type == 7 || type == 8 /* SDL_SENSOR_ORIENTATION (lime-switch extension) */) {

				NXConsoleSensor sensor = { i, NULL, -1 };
				SensorList (type).push_back (sensor);

			}

		}

	}


	bool SDLSensor::ProcessEvent (SDL_Event* event, SensorEvent* sensorEvent) {

		if (event->type != SDL_SENSORUPDATE) return false;

		// `which` is the instance id, not a device index: each open sensor is
		// matched by the instance id it got when it was opened
		for (size_t i = 0; i < accelerometers.size (); i++) {

			if (accelerometers[i].sensor && accelerometers[i].instanceID == event->sensor.which) {

				// Meters per second squared per axis, gravity included
				sensorEvent->type = SENSOR_ACCELEROMETER;
				sensorEvent->id = 0;
				sensorEvent->x = event->sensor.data[0];
				sensorEvent->y = event->sensor.data[1];
				sensorEvent->z = event->sensor.data[2];
				return true;

			}

		}

		for (size_t i = 0; i < illuminanceSensors.size (); i++) {

			if (illuminanceSensors[i].sensor && illuminanceSensors[i].instanceID == event->sensor.which) {

				// The illuminance sensor reports one value in lux, which the
				// dispatch carries in x. Its type field is unused on the Haxe
				// side, which dispatches through the id
				sensorEvent->type = SENSOR_GYROSCOPE;
				// The illuminance sensor takes the id after the gyroscopes
				sensorEvent->id = (int)gyroscopes.size () + 1;
				sensorEvent->x = event->sensor.data[0];
				sensorEvent->y = 0;
				sensorEvent->z = 0;
				return true;

			}

		}

		for (size_t i = 0; i < orientationSensors.size (); i++) {

			if (orientationSensors[i].sensor && orientationSensors[i].instanceID == event->sensor.which) {

				// Euler angles in degrees around x, y and z, computed by the
				// console from its sensors, so they hold while at rest
				sensorEvent->type = SENSOR_GYROSCOPE;
				sensorEvent->id = (int)gyroscopes.size () + 2;
				sensorEvent->x = event->sensor.data[0];
				sensorEvent->y = event->sensor.data[1];
				sensorEvent->z = event->sensor.data[2];
				return true;

			}

		}

		for (size_t i = 0; i < gyroscopes.size (); i++) {

			if (gyroscopes[i].sensor && gyroscopes[i].instanceID == event->sensor.which) {

				// Radians a second around each axis
				sensorEvent->type = SENSOR_GYROSCOPE;
				sensorEvent->id = (int)i + 1;
				sensorEvent->x = event->sensor.data[0];
				sensorEvent->y = event->sensor.data[1];
				sensorEvent->z = event->sensor.data[2];
				return true;

			}

		}

		return false;

	}


	bool SDLSensor::SetEnabled (int id, bool enabled) {

		if (id == 0) {

			// The console accelerometer, opened only while enabled like the
			// gyroscopes
			if (accelerometers.empty ()) {

				return SDLJoystick::SetAccelerometerEnabled (enabled);

			}

			NXConsoleSensor& accelerometer = accelerometers[0];

			if (enabled && !accelerometer.sensor) {

				accelerometer.sensor = SDL_SensorOpen (accelerometer.deviceIndex);
				if (!accelerometer.sensor) return false;
				accelerometer.instanceID = SDL_SensorGetInstanceID (accelerometer.sensor);

			} else if (!enabled && accelerometer.sensor) {

				SDL_SensorClose (accelerometer.sensor);
				accelerometer.sensor = NULL;
				accelerometer.instanceID = -1;

			}

			return true;

		}

		if (id >= 1 && id <= (int)gyroscopes.size ()) {

			// Open only while enabled, as a sensor that is open reports many
			// times a second, which uses power and wakes an idle frame loop
			NXConsoleSensor& gyroscope = gyroscopes[id - 1];

			if (enabled && !gyroscope.sensor) {

				gyroscope.sensor = SDL_SensorOpen (gyroscope.deviceIndex);
				if (!gyroscope.sensor) return false;
				gyroscope.instanceID = SDL_SensorGetInstanceID (gyroscope.sensor);

			} else if (!enabled && gyroscope.sensor) {

				SDL_SensorClose (gyroscope.sensor);
				gyroscope.sensor = NULL;
				gyroscope.instanceID = -1;

			}

			return true;

		}

		// The illuminance sensor takes the id after the gyroscopes, which is
		// the one the application registers it under
		if (!illuminanceSensors.empty () && id == (int)gyroscopes.size () + 1) {

			NXConsoleSensor& illuminance = illuminanceSensors[0];

			if (enabled && !illuminance.sensor) {

				illuminance.sensor = SDL_SensorOpen (illuminance.deviceIndex);
				if (!illuminance.sensor) return false;
				illuminance.instanceID = SDL_SensorGetInstanceID (illuminance.sensor);

			} else if (!enabled && illuminance.sensor) {

				SDL_SensorClose (illuminance.sensor);
				illuminance.sensor = NULL;
				illuminance.instanceID = -1;

			}

			return true;

		}

		// The orientation takes the id after the illuminance one
		if (!orientationSensors.empty () && id == (int)gyroscopes.size () + 2) {

			NXConsoleSensor& orientation = orientationSensors[0];

			if (enabled && !orientation.sensor) {

				orientation.sensor = SDL_SensorOpen (orientation.deviceIndex);
				if (!orientation.sensor) return false;
				orientation.instanceID = SDL_SensorGetInstanceID (orientation.sensor);

			} else if (!enabled && orientation.sensor) {

				SDL_SensorClose (orientation.sensor);
				orientation.sensor = NULL;
				orientation.instanceID = -1;

			}

			return true;

		}

		return false;

	}


	int Sensor::GetGyroscopeCount () {

		return SDLSensor::GetGyroscopeCount ();

	}


	bool Sensor::SetEnabled (int id, bool enabled) {

		return SDLSensor::SetEnabled (id, enabled);

	}


}

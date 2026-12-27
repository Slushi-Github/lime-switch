package internal.macros;

import haxe.macro.*;
import haxe.macro.Expr;

/**
	Switch sensor wiring for `lime._internal.backend.native.NativeApplication`.

	Upstream registers the console sensors and listens for their events only on
	iOS, Android and tvOS. This patches the class so Switch does the same with
	the console accelerometer, gyroscopes and illuminance sensor, the same way
	`ApplicationMacro` patches `lime.app.Application`.

	The injector only acts when the app targets Switch.
 */
@:noCompletion
final class NativeApplicationSensorMacro
{
	public static function init():Void
	{
		Compiler.addGlobalMetadata("lime._internal.backend.native.NativeApplication", "@:build(internal.macros.NativeApplicationSensorMacro.build())", false, true, false);
	}

	public static function build():Array<haxe.macro.Expr.Field>
	{
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		for (field in fields)
		{
			switch (field.kind)
			{
				case FFun(fn) if (field.name == "new"):
					patchNew(fn);

				case FFun(fn) if (field.name == "exec"):
					patchExec(fn);

				default:
			}
		}

		return fields;
	}

	// Registers the console sensors after Lime's own registration, which the
	// accelerometer skips on Switch
	private static function patchNew(fn:haxe.macro.Expr.Function):Void
	{

		final body = fn.expr ?? macro {};

		// No `#if` here: the compiler would evaluate it while this macro runs,
		// where `macro` is defined, and drop the whole block
		fn.expr = macro {
			$body;
			Sensor.registerSensor(SensorType.ACCELEROMETER, 0);
			// The gyroscopes are registered after these from the gyroscope
			// count, which is 1 for the console: the light sensor takes the
			// next id and the orientation the one after it
			Sensor.registerSensor(SensorType.LIGHT, 2);
			Sensor.registerSensor(SensorType.ORIENTATION, 3);
		};
	}

	// Listens for the sensor events, which Lime only wires up on iOS, Android
	// and tvOS
	private static function patchExec(fn:haxe.macro.Expr.Function):Void
	{
		final body = fn.expr ?? macro {};

		// The registration goes right after the orientation one, the same spot
		// upstream puts the sensor one on iOS, Android and tvOS: the
		// application must exist first. Registering at the top of exec(),
		// before the app is created, crashes when the first sensor event
		// arrives
		final statements = switch (body.expr)
		{
			case EBlock(statements): statements;
			case _: [body];
		};

		final patched = new Array<Expr>();
		var inserted = false;

		for (statement in statements)
		{
			patched.push(statement);

			if (!inserted)
			{
				switch (statement.expr)
				{
					case ECall(e, _):
						if (haxe.macro.ExprTools.toString(e) == "NativeCFFI.lime_orientation_event_manager_register")
						{
							patched.push(macro NativeCFFI.lime_sensor_event_manager_register(handleSensorEvent, sensorEventInfo));
							inserted = true;
						}
					case _:
				}
			}
		}

		fn.expr = {
			pos: body.pos,
			expr: EBlock(patched)
		};
	}
}

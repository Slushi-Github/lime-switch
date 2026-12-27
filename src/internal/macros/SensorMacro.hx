package internal.macros;

import haxe.macro.*;

/**
	Appends the Switch-only sensor types to `lime.system.SensorType` and
	`lime.ui.GamepadSensorType`.

	`LIGHT` and `ORIENTATION` expose the console's illuminance sensor and the
	attitude the console computes from its sensors; `ORIENTATION`,
	`ORIENTATION_LEFT` and `ORIENTATION_RIGHT` expose the attitude of the
	controllers. None of them has a counterpart in other targets, so the
	types only exist there.

	The injector only acts when the app targets Switch.
 */
@:noCompletion
final class SensorMacro
{
	public static function init():Void
	{
		Compiler.addGlobalMetadata("lime.system.SensorType", "@:build(internal.macros.SensorMacro.build())", false, true, false);
		// Enum abstracts only pick up global `@:build` metadata when the match
		// is recursive
		Compiler.addGlobalMetadata("lime.ui.GamepadSensorType", "@:build(internal.macros.SensorMacro.buildGamepadSensorType())", true, true, false);
	}

	public static function build():Array<haxe.macro.Expr.Field>
	{
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		addConstructor(fields, "LIGHT", null);
		addConstructor(fields, "ORIENTATION", null);

		return fields;
	}

	public static function buildGamepadSensorType():Array<haxe.macro.Expr.Field>
	{
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		// The values match SDL's sensor types, which the gamepad readings carry
		addConstructor(fields, "ORIENTATION", macro 8);
		addConstructor(fields, "ORIENTATION_LEFT", macro 9);
		addConstructor(fields, "ORIENTATION_RIGHT", macro 10);

		return fields;
	}

	private static function addConstructor(fields:Array<haxe.macro.Expr.Field>, name:String, value:haxe.macro.Expr):Void
	{
		for (field in fields)
		{
			if (field.name == name)
			{
				return;
			}
		}

		fields.push({
			pos: Context.currentPos(),
			name: name,
			kind: FVar(null, value)
		});
	}
}

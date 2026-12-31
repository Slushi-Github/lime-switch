package internal.macros;

#if macro
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
	Replaces the console information getters of `lime.system.System` on
	Switch.

	Lime has no `switch` branch in those getters, so `platformName`,
	`platformVersion`, `deviceModel` and `deviceVendor` stay `null` without
	ever calling a native function. This patch fills them from
	`internal.SwitchSystemInfo`, which reads libnx's `set:sys` values.
	`platformLabel` is left alone: Lime's generic fallback already formats it
	from `platformName` and `platformVersion`.

	The injector only acts when the app targets Switch.
 */
@:noCompletion
final class SystemInfoMacro
{
	public static function init():Void
	{
		#if macro
		Compiler.addGlobalMetadata("lime.system.System", "@:build(internal.macros.SystemInfoMacro.build())", false, true, false);
		#end
	}

	public static function build():Array<haxe.macro.Expr.Field>
	{
		#if macro
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		for (field in fields)
		{
			switch (field.kind)
			{
				case FFun(fn):
					switch (field.name)
					{
						case "get_platformName":
							fn.expr = macro {
								if (__platformName == null)
								{
									__platformName = internal.SwitchSystemInfo.platformName();
								}

								return __platformName;
							};

						case "get_platformVersion":
							fn.expr = macro {
								if (__platformVersion == null)
								{
									__platformVersion = internal.SwitchSystemInfo.platformVersion();
								}

								return __platformVersion;
							};

						case "get_deviceModel":
							fn.expr = macro {
								if (__deviceModel == null)
								{
									__deviceModel = internal.SwitchSystemInfo.deviceModel();
								}

								return __deviceModel;
							};

						case "get_deviceVendor":
							fn.expr = macro {
								if (__deviceVendor == null)
								{
									__deviceVendor = internal.SwitchSystemInfo.deviceVendor();
								}

								return __deviceVendor;
							};

						default:
					}

				default:
			}
		}

		return fields;
		#else
		return null;
		#end
	}
}

package switchlib.macros;

#if macro
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
	Bakes the `LIME_SWITCH_ROOT_PATH` define value into SwitchRootsLibrary.
 */
@:noCompletion
final class SwitchRootsMacro
{
	public static macro function getCustomRoot():Expr
	{
		#if macro
		final value = Context.definedValue("LIME_SWITCH_ROOT_PATH");
		return macro $v{value};
		#else
		return null;
		#end
	}
}

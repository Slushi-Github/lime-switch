package lime.switchlib;

/**
 * Routes hxcpp's internal errors through the native crash handler.
 * Installed from `SwitchRootsLibrary.init()`, which ApplicationMacro injects
 * into `lime.app.Application.new()`.
 */
@:cppFileCode('extern "C" void nxCrashReport(const char *reason);')
@:keep
@:noCompletion
final class CrashHandler
{
	public static var installed(default, null):Bool = false;

	@:keep
	public static function install():Void
	{
		if (installed)
		{
			return;
		}

		installed = true;

		#if switch
		// The handler is a Haxe closure: hxcpp passes it as a Dynamic, which is
		// what __hxcpp_set_critical_error_handler() expects.
		untyped __cpp__("__hxcpp_set_critical_error_handler({0})", function(message:String) {
			untyped __cpp__("nxCrashReport({0}.utf8_str())", message);
		});
		#end
	}

	/**
		Hands a fatal error to hxcpp's critical error path, which the handler
		installed above turns into a native report and the crash screen. The
		Haxe stack is captured before the report is written. Does not return.
	 */
	@:keep
	public static function report(message:String):Void
	{
		#if switch
		install();
		untyped __cpp__("hx::CriticalError({0}, false)", message);
		#else
		throw message;
		#end
	}
}

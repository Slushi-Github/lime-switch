package switchlib.macros;

#if macro
import haxe.macro.Compiler;
import haxe.macro.Context;
import haxe.macro.Expr;
#end

/**
	Appends `SwitchRootsLibrary.init()` at the end of
	`lime.app.Application.new()`.

	`init()` registers a global `@:build` on the class, so the constructor is
	already patched when `ApplicationMain.create()` types `new Application()`.
	`ApplicationMain` calls `ManifestResources.init()` right after that
	constructor returns, and the manifest resolves its assets from
	`System.applicationDirectory`, so the root has to be in place by then.

	The injector only acts when the app targets Switch.
 */
@:noCompletion
final class ApplicationMacro
{
	public static function init():Void
	{
		#if macro
		// The download screen is an OpenFL UI. If the define asks for it but
		// the project is a bare Lime app, fail with an actionable message
		// before the compiler starts reporting missing openfl.* types.
		if (Context.defined("LIME_SWITCH_DOWNLOAD_ASSETS_URL") && !Context.defined("openfl"))
		{
			Context.fatalError(
				"lime-switch: LIME_SWITCH_DOWNLOAD_ASSETS_URL is set, but this project is not built with OpenFL. "
				+ "The assets download screen is an OpenFL UI and that build mode is not compatible. "
				+ "Build the project with OpenFL or remove the define.",
				Context.currentPos());
		}

		Compiler.addGlobalMetadata("lime.app.Application", "@:build(switchlib.macros.ApplicationMacro.build())", false, true, false);

		// Bare Lime apps use Lime's own ApplicationMain, which calls
		// ManifestResources.init() before the Application constructor runs.
		// The asset root must already be "romfs:/" when that call reads
		// System.applicationDirectory, or the manifest path becomes
		// "nullmanifest/default.json". OpenFL's ApplicationMain calls it later,
		// so this is only needed for the Lime template, but it is harmless for
		// both.
		Compiler.addGlobalMetadata("ManifestResources", "@:build(switchlib.macros.ApplicationMacro.buildManifestResources())", false, true, false);
		#end
	}

	public static function buildManifestResources():Array<Field>
	{
		#if macro
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		for (field in fields)
		{
			if (field.name != "init")
			{
				continue;
			}

			switch (field.kind)
			{
				case FFun(fn):

					var body = fn.expr;

					if (body == null)
					{
						body = macro {};
					}

					fn.expr = macro {
						switchlib.SwitchRootsLibrary.init();
						$body;
					};

				default:
			}
		}

		return fields;
		#else
		return null;
		#end
	}

	public static function build():Array<Field>
	{
		#if macro
		final fields = Context.getBuildFields();

		if (!Context.defined("switch"))
		{
			return fields;
		}

		for (field in fields)
		{
			if (field.name != "new")
			{
				continue;
			}

			switch (field.kind)
			{
				case FFun(fn):

					var body = fn.expr;

					if (body == null)
					{
						body = macro {};
					}

					fn.expr = macro {
						$body;
						switchlib.SwitchRootsLibrary.init();
					};

				default:
			}
		}

		return fields;
		#else
		return null;
		#end
	}
}

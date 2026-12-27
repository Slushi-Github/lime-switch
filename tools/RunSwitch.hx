import haxe.Json;
import haxe.Unserializer;

import sys.FileSystem;
import sys.io.File;

import hxp.Haxelib;
import hxp.Log;
import hxp.Path;

import lime.tools.HXProject;

import internal.build.SwitchPlatform;

/**
	Entry point for `haxelib run lime-switch <command> <project-data> [flags]`.

	Lime's CommandLineTools serializes the whole HXProject with
	haxe.Serializer, writes it to a temporary file and invokes this script.
	The flow here mirrors lime.tools.PlatformTargetMain: the unserializer
	needs a class resolver because the project data references Lime types,
	and the arguments after `-args` are forwarded to the platform.
 */
class RunSwitch
{
	static function main():Void
	{
		final arguments = Sys.args();
		var projectDirectory = null;

		// When invoked through `haxelib run`, the current directory is the
		// haxelib directory and the project directory is appended as the last
		// argument. Move there before resolving any haxelib (lime, hxcpp,
		// hx-nx-runtime), exactly like lime.tools.PlatformTargetMain does.
		while (arguments.length > 0)
		{
			final last = arguments[arguments.length - 1];

			if (last == null || last == "")
			{
				arguments.pop();
				continue;
			}

			if (FileSystem.exists(last) && FileSystem.isDirectory(last))
			{
				projectDirectory = last;
				arguments.pop();
			}

			break;
		}

		if (projectDirectory != null)
		{
			Sys.setCwd(projectDirectory);
		}

		var additionalArguments:Array<String> = [];
		var catchArguments = false;
		var positional:Array<String> = [];
		var traceEnabled = true;

		for (argument in arguments)
		{
			if (catchArguments)
			{
				additionalArguments.push(argument);
			}
			else if (argument == "-v" || argument == "-verbose")
			{
				Log.verbose = true;
			}
			else if (argument == "-args")
			{
				catchArguments = true;
			}
			else if (argument == "-notrace")
			{
				traceEnabled = false;
			}
			else if (argument == "-nocolor")
			{
				Log.enableColor = false;
			}
			else if (argument == "-debug")
			{
				// Kept for compatibility with the built-in targets.
			}
			else
			{
				positional.push(argument);
			}
		}

		if (positional.length < 2)
		{
			Log.error("Usage: haxelib run lime-switch <command> <project-data>");
			Sys.exit(1);
			return;
		}

		var command = positional.shift();
		var projectFile = positional.shift();

		if (!FileSystem.exists(projectFile))
		{
			Log.error('lime-switch: Project data file not found at $projectFile');
			Sys.exit(1);
			return;
		}

		try
		{
			var unserializer = new Unserializer(File.getContent(projectFile));
			unserializer.setResolver(cast {resolveEnum: Type.resolveEnum, resolveClass: resolveClass});
			var project:HXProject = unserializer.unserialize();

			if (project == null)
			{
				Log.error("lime-switch: Empty project data");
				Sys.exit(1);
				return;
			}

			// The handler runs in a separate process, so the HXProject statics
			// that Lime sets while parsing project.xml are missing here. Restore
			// them before SwitchPlatform creates its default project, otherwise
			// it would fall back to the host target (linux/windows/mac).
			HXProject._command = command;
			HXProject._debug = project.debug;
			HXProject._target = project.target;
			HXProject._targetFlags = project.targetFlags;
			HXProject._templatePaths = project.templatePaths;
			HXProject._environment = project.environment;
			HXProject._projectFilePath = project.projectFilePath;

			overrideLimePath(project);

			var platform = new SwitchPlatform(command, project, project.targetFlags);
			platform.traceEnabled = traceEnabled;
			platform.execute(additionalArguments);
		}
		catch (e:Dynamic)
		{
			Log.error(e);
			Sys.exit(1);
		}
	}

	private static function overrideLimePath(project:HXProject):Void
	{
		final limePath = findLimeCheckout(project);

		if (limePath != null)
		{
			Haxelib.setOverridePath(new Haxelib("lime"), limePath);
		}
	}

	/**
		Restores the Lime checkout that the Lime process actually loaded.

		That process parses `project.xml` (including `<haxelib name="lime"
		path="...">`, `--haxelib-lime=...`, custom repositories and a project
		local `.haxelib/`) and fills `Haxelib.pathOverrides`, but this script
		runs in another process and `HXProject` does not serialize those
		overrides. Lime's own `include.xml` adds `<limeRoot>/templates` to
		`project.templatePaths`, so that path identifies the checkout that was
		really used.
	**/
	private static function findLimeCheckout(project:HXProject):String
	{
		if (project.templatePaths == null)
		{
			return null;
		}

		for (templatePath in project.templatePaths)
		{
			if (templatePath == null)
			{
				continue;
			}

			final path = Path.standardize(templatePath);

			if (Path.withoutDirectory(path) != "templates")
			{
				continue;
			}

			final root = Path.directory(path);

			if (isLimeCheckout(root))
			{
				return root;
			}
		}

		return null;
	}

	private static function isLimeCheckout(path:String):Bool
	{
		final jsonPath = Path.combine(path, "haxelib.json");

		if (!FileSystem.isDirectory(path)
			|| !FileSystem.exists(jsonPath)
			|| !FileSystem.exists(Path.combine(path, "include.xml")))
		{
			return false;
		}

		try
		{
			final json:Dynamic = Json.parse(File.getContent(jsonPath));
			return json != null && json.name == "lime";
		}
		catch (e:Dynamic)
		{
			return false;
		}
	}

	private static function resolveClass(name:String):Class<Dynamic>
	{
		var result = Type.resolveClass(name);

		if (result == null)
		{
			result = HXProject;
		}

		return result;
	}
}

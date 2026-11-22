import haxe.Unserializer;

import sys.FileSystem;
import sys.io.File;

import hxp.Log;

import lime.tools.HXProject;

import switchlib.SwitchPlatform;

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
			Log.error('lime-switch: project data file not found at $projectFile');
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
				Log.error("lime-switch: empty project data");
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

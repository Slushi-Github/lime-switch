package internal.build.support;

import haxe.Json;
import sys.io.File;
import sys.FileSystem;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;

using StringTools;

/**
	Host process, filesystem and haxelib helpers shared by the Switch build
	commands.
**/
@:noCompletion
final class SwitchProcess
{
	/**
	 * True when `name` resolves to an executable in PATH. `where` is part of
	 * "cmd.exe" on Windows; on Unix the check runs through "/bin/sh", so it also
	 * fails when sh itself is missing (the Makefile recipes need it).
	**/
	public static function commandAvailable(name:String):Bool
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			return Sys.command('cmd /c where ' + name + ' >nul 2>nul') == 0;
		}

		return Sys.command('command -v ' + name + ' >/dev/null 2>&1') == 0;
	}

	/**
	 * Runs a command and returns its real exit code.
	 *
	 * hxp's `System.runCommand()` throws on a non-zero exit, so the code is
	 * lost (and with `ignoreErrors` it swallows the failure and returns 0).
	 * `Sys.command()` returns it and quotes the arguments on both Windows and
	 * Unix; the working directory is handled here because `Sys.command()`
	 * does not change it.
	**/
	public static function runCommandExitCode(command:String, args:Array<String>, workingDirectory:String = ""):Int
	{
		final previousDirectory = Sys.getCwd();
		var exitCode = 1;

		try
		{
			if (workingDirectory != "")
			{
				Sys.setCwd(workingDirectory);
			}

			exitCode = Sys.command(command, args);
		}
		catch (e:Dynamic)
		{
			exitCode = 1;
		}

		if (workingDirectory != "")
		{
			try
			{
				Sys.setCwd(previousDirectory);
			}
			catch (e:Dynamic) {}
		}

		return exitCode;
	}

	/**
	 * Whether `runCommandExitCode` returned a child stopped by a signal (for
	 * example Ctrl+C) instead of a real non-zero exit status. `Sys.command`
	 * runs through `system()`, which reports a signaled child as
	 * `signal << 8` on POSIX (SIGINT is 512); some shells report the same as
	 * `128 + signal` (SIGINT 130, SIGQUIT 131, SIGTERM 143). On Windows the
	 * equivalent is `STATUS_CONTROL_C_EXIT` (0xC000013A).
	**/
	public static function wasInterrupted(exitCode:Int):Bool
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			return exitCode == -1073741510;
		}

		if ((exitCode & 0xFF00) != 0)
		{
			return true;
		}

		return exitCode == 130 || exitCode == 131 || exitCode == 143;
	}

	/**
	 * Removes a build artifact or symlink without following it.
	**/
	public static function removePath(path:String):Void
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			var winPath = path.replace("/", "\\");

			// A trailing separator would escape the closing quote.
			while (winPath.length > 0 && winPath.charAt(winPath.length - 1) == "\\")
			{
				winPath = winPath.substr(0, winPath.length - 1);
			}

			// `rmdir` deletes a directory link without following it and
			// fails on a real directory or a file. The recursive delete
			// handles a real directory, `del` handles a file.
			//
			// FileSystem.exists() is not checked first: a symlink whose
			// target was moved is reported as missing, but it still has to
			// be removed or `mklink` will fail with "already exists".
			if (Sys.command('cmd /c rmdir "' + winPath + '" 2>nul') != 0
				&& Sys.command('cmd /c rmdir /S /Q "' + winPath + '" 2>nul') != 0)
			{
				Sys.command('cmd /c del /F /Q "' + winPath + '" 2>nul');
			}

			return;
		}

		// `rm -rf` exits with 0 when the path is already gone.
		if (runCommandExitCode("rm", ["-rf", path]) != 0)
		{
			Log.warn('lime-switch: could not remove $path');
		}
	}

	public static function getHaxelibClassPath(path:String):String
	{
		final classPath = getHaxelibField(path, "classPath");
		return Path.combine(path, classPath != "" ? classPath : "src");
	}

	public static function getHaxelibField(path:String, field:String):String
	{
		try
		{
			final json:Dynamic = Json.parse(File.getContent(Path.combine(path, "haxelib.json")));

			if (json != null && Reflect.hasField(json, field) && Reflect.field(json, field) != null)
			{
				return Std.string(Reflect.field(json, field));
			}
		}
		catch (e:Dynamic) {}

		return "";
	}

	public static function getLimeVersionProblem(limePath:String):String
	{
		final versionString = getHaxelibField(limePath, "version");

		if (versionString == "")
		{
			return 'could not read Lime version from ${Path.combine(limePath, "haxelib.json")}';
		}

		final parts = versionString.split(".");
		final major = Std.parseInt(parts[0]);
		final minor = parts.length > 1 ? Std.parseInt(parts[1]) : null;

		if (major == null || minor == null)
		{
			return 'could not parse Lime version "$versionString" at $limePath';
		}

		if (major < 8 || (major == 8 && minor < 4))
		{
			return 'Lime 8.4 or newer is required (found $versionString at $limePath)';
		}

		return null;
	}
}

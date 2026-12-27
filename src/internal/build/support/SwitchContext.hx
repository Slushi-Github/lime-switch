package internal.build.support;

import sys.FileSystem;
import hxp.Haxelib;
import hxp.Path;
import lime.tools.HXProject;

using StringTools;

/**
	Shared paths and project settings for one `SwitchPlatform` run.

	Keeping this state in a small object lets the command implementations
	(`SwitchAppBuilder`, `SwitchAppUpdater`, `SwitchPackager`, ...) stay focused
	on their own part of the build instead of reaching into `SwitchPlatform`.
**/
@:noCompletion
final class SwitchContext
{
	public static inline final HAXELIB_NAME = "lime-switch";
	public static inline final OUTPUT_DIRECTORY = "switch";
	public static inline final NATIVE_PROJECT_DIRECTORY = "project";
	public static inline final NATIVE_OUTPUT_DIRECTORY = "project/build";
	public static inline final LIME_LIBRARY = "liblime.a";
	public static inline final DEPLOY_DIRECTORY = "deploys";
	public static inline final COPY_CONTENT_DIRECTORY = "COPY_CONTENT_TO_SD";
	public static inline final INSTRUCTIONS_FILE = "INSTRUCTIONS.txt";

	public final project:HXProject;
	public final targetDirectory:String;
	public final targetType:String;
	public final buildType:String;
	public final applicationDirectory:String;
	public final executablePath:String;
	public final switchAssetsDirectory:String;
	public final targetFlags:Map<String, String>;
	public final haxeflags:Array<String>;
	public final noOutput:Bool;

	public function new(project:HXProject, targetDirectory:String, applicationDirectory:String, executablePath:String,
			switchAssetsDirectory:String, targetType:String, buildType:String, targetFlags:Map<String, String>,
			haxeflags:Array<String>, noOutput:Bool)
	{
		this.project = project;
		this.targetDirectory = targetDirectory;
		this.applicationDirectory = applicationDirectory;
		this.executablePath = executablePath;
		this.switchAssetsDirectory = switchAssetsDirectory;
		this.targetType = targetType;
		this.buildType = buildType;
		this.targetFlags = targetFlags;
		this.haxeflags = haxeflags;
		this.noOutput = noOutput;
	}

	public function getLimeSwitchPath():String
	{
		return Haxelib.getPath(new Haxelib(HAXELIB_NAME));
	}

	/**
	 * Returns the path to the lime-switch library file.
	**/
	public function getLimeLibraryPath():String
	{
		return Path.combine(getLimeSwitchPath(), NATIVE_OUTPUT_DIRECTORY + "/" + LIME_LIBRARY);
	}

	/**
	 * Get the value of `LIME_SWITCH_ROOT_PATH`
	**/
	public function getExternalRoot():String
	{
		var value = project.haxedefs.get("LIME_SWITCH_ROOT_PATH");

		if (value == null || value == "")
		{
			value = project.defines.get("LIME_SWITCH_ROOT_PATH");
		}

		return (value == null || value == "") ? null : value;
	}

	public function getDefine(name:String):String
	{
		try
		{
			if (project.defines != null && project.defines.exists(name))
			{
				final value:Dynamic = project.defines.get(name);

				if (value != null)
					return Std.string(value);
			}
		}
		catch (e:Dynamic) {}

		try
		{
			final env = Sys.getEnv(name);

			if (env != null && StringTools.trim(env) != "")
				return env;
		}
		catch (e:Dynamic) {}

		return null;
	}

	public function getAssetsVersion():String
	{
		final value = getDefine("LIME_SWITCH_DOWNLOAD_ASSETS_VERSION");

		if (value != null && StringTools.trim(value) != "")
			return StringTools.trim(value);

		if (project.meta != null && project.meta.version != null && project.meta.version != "")
			return project.meta.version;

		return "0.0.0";
	}

	public function isVulkanEnabled():Bool
	{
		return project.haxedefs.exists("lime_vulkan")
			|| project.haxedefs.exists("lime-vulkan")
			|| project.defines.exists("lime_vulkan")
			|| project.defines.exists("lime-vulkan");
	}

	/**
	 * True when the assets were staged outside the NRO and actually contain
	 * files. That is the only case where the package needs a
	 * `COPY_CONTENT_TO_SD` folder.
	**/
	public function hasStagedAssets():Bool
	{
		if (getExternalRoot() == null)
		{
			return false;
		}

		return hasFiles(Path.combine(switchAssetsDirectory, "romfs"));
	}

	private static function hasFiles(directory:String):Bool
	{
		if (!FileSystem.exists(directory) || !FileSystem.isDirectory(directory))
		{
			return false;
		}

		for (entry in FileSystem.readDirectory(directory))
		{
			final fullPath = Path.combine(directory, entry);

			if (!FileSystem.isDirectory(fullPath) || hasFiles(fullPath))
			{
				return true;
			}
		}

		return false;
	}
}

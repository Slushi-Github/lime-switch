package internal.build;

import sys.io.File;
import sys.FileSystem;
import hxp.HXML;
import hxp.Path;
import hxp.System;
import lime.tools.Architecture;
import lime.tools.HXProject;
import lime.tools.Orientation;
import lime.tools.PlatformTarget;
import lime.tools.ProjectHelper;
import internal.build.commands.SwitchBuilder;
import internal.build.commands.SwitchNativeBuilder;
import internal.build.commands.SwitchPackager;
import internal.build.commands.SwitchRunner;
import internal.build.support.SwitchContext;

/**
	Nintendo Switch target handler for Lime.

	The native part (liblime.a) is rebuilt from Lime's own sources into
	`lime-switch/project/build/liblime.a`. `lime-switch/project` mirrors a Lime
	project directory: limeUpstream/{src,include,lib} are symlinks into the Lime
	checkout, while src/ holds lime-switch's own Switch overrides and Build.xml
	drives the build. The build works without modifying Lime.

	The command implementations live under `src/internal/build/commands/`
	(`SwitchBuilder`, `SwitchNativeBuilder`, `SwitchPackager`, `SwitchRunner`),
	with shared build state and checks under `src/internal/build/support/`.
	The final NRO is linked by `SwitchLinker` using devkitPro's libnx Makefile
	rules.
 */
class SwitchPlatform extends PlatformTarget
{
	private var context:SwitchContext;

	public function new(command:String, _project:HXProject, targetFlags:Map<String, String>)
	{
		super(command, _project, targetFlags);

		var defaults = new HXProject();

		defaults.meta =
			{
				title: "MyApplication",
				description: "",
				packageName: "com.example.myapp",
				version: "1.0.0",
				company: "",
				companyUrl: "",
				buildNumber: null,
				companyId: ""
			};

		defaults.app =
			{
				main: "Main",
				file: "MyApplication",
				path: "Export",
				preloader: "",
				swfVersion: 17,
				url: "",
				init: null
			};

		defaults.window =
			{
				width: 1280,
				height: 720,
				parameters: "{}",
				background: 0xFFFFFF,
				fps: 60,
				hardware: true,
				display: 0,
				resizable: true,
				borderless: false,
				orientation: Orientation.AUTO,
				vsync: false,
				fullscreen: false,
				allowHighDPI: false,
				alwaysOnTop: false,
				antialiasing: 0,
				allowShaders: true,
				requireShaders: false,
				depthBuffer: true,
				stencilBuffer: true,
				colorDepth: 32,
				maximized: false,
				minimized: false,
				hidden: false,
				title: ""
			};

		defaults.architectures = [ARM64];

		for (i in 1...project.windows.length)
		{
			defaults.windows.push(defaults.window);
		}

		defaults.merge(project);
		project = defaults;

		// Lime defines `lime-curl` for Switch before it processes lime-switch,
		// but curl is not compiled for this target.
		project.haxedefs.remove("lime-curl");
		project.defines.remove("lime-curl");

		// Audio on Switch is managed by OpenAL Soft plus Lime's own Vorbis
		// bindings for Ogg and the PCM decoder for WAV, never SDL_sound.
		// Lime defines `lime_sdl_sound` for every native target, but that
		// code path is not compiled into liblime.a here (see
		// project/Build.xml), so drop it from the Haxe build.
		project.haxedefs.remove("lime_sdl_sound");
		project.defines.remove("lime_sdl_sound");


		for (excludeArchitecture in project.excludeArchitectures)
		{
			project.architectures.remove(excludeArchitecture);
		}

		final targetType = "cpp";
		final outputDirectory = project.config.getString("switch.output-directory", SwitchContext.OUTPUT_DIRECTORY);
		targetDirectory = Path.combine(project.app.path, outputDirectory);
		final applicationDirectory = targetDirectory + "/bin/";
		final executablePath = Path.combine(applicationDirectory, project.app.file);
		final switchAssetsDirectory = Path.combine(applicationDirectory, "SWITCH_ASSETS");

		context = new SwitchContext(
			project,
			targetDirectory,
			applicationDirectory,
			executablePath,
			switchAssetsDirectory,
			targetType,
			buildType,
			targetFlags,
			project.haxeflags,
			noOutput
		);
	}

	//////////////////////////////////
	// Commands
	//////////////////////////////////

	public override function build():Void
	{
		SwitchBuilder.build(context);
	}

	public override function clean():Void
	{
		if (FileSystem.exists(targetDirectory))
		{
			System.removeDirectory(targetDirectory);
		}
	}

	/**
	 * Exports the project to a ZIP package.
	**/
	public override function deploy():Void
	{
		SwitchPackager.deploy(context, additionalArguments);
	}

	public override function display():Void
	{
		if (project.targetFlags.exists("output-file"))
		{
			Sys.println(context.executablePath);
			return;
		}

		Sys.println(getDisplayHXML().toString());
	}

	public override function rebuild():Void
	{
		SwitchNativeBuilder.rebuild(context);
	}

	public override function run():Void
	{
		SwitchRunner.run(context);
	}

	public override function update():Void
	{
		SwitchBuilder.update(context);
	}

	/**
	 * Watch for file changes.
	**/
	public override function watch():Void
	{
		final hxml = getDisplayHXML();

		if (hxml == null)
		{
			return;
		}

		final dirs = hxml.getClassPaths(true);
		final command = ProjectHelper.getCurrentCommand();

		System.watch(command, dirs);
	}

	@ignore public override function install():Void {}
	@ignore public override function trace():Void {}
	@ignore public override function uninstall():Void {}

	//////////////////////////////////
	// Helpers
	//////////////////////////////////

	/**
	 * Return the HXML to use for the display.
	 *
	 * @return HXML
	*/
	private override function getDisplayHXML():HXML
	{
		final path = targetDirectory + "/haxe/" + buildType + ".hxml";

		if (FileSystem.exists(path))
		{
			return File.getContent(path);
		}

		final context = project.templateContext;
		final hxml = HXML.fromString(context.HAXE_FLAGS);
		hxml.addClassName(context.APP_MAIN);
		hxml.cpp = "_";
		hxml.noOutput = true;

		return hxml;
	}
}

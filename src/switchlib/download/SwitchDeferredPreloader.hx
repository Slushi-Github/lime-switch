package switchlib.download;

#if openfl
import lime.app.Application;
import lime.utils.Preloader;
import openfl.Lib;
import openfl.events.Event;
#end

/**
	Lime preloader that decides whether the assets have to be downloaded before
	starting the app.

	`ApplicationMain.create()` calls `app.preloader.load()` right before
	`app.exec()`. This override starts the worker and returns immediately, so
	`exec()` begins running the render loop. The worker either decides that the
	installed assets are current (the real `load()` runs on the next frame) or
	asks for the screen to be shown. The screen is always attached from the
	frame callback, never from the worker thread.

	When an update is available the screen asks the user first: A installs
	it, B skips it (only when `LIME_SWITCH_DOWNLOAD_ASSETS_OPTIONAL` is set,
	otherwise B exits the app). After a failure, A retries and B exits.

	When `LIME_SWITCH_DOWNLOAD_ASSETS_RESTART` is set and the assets were just
	installed, the real preloader is not started: the screen shows a short
	notice and the app exits back to the homebrew menu, so the next launch
	uses the new files.
**/
#if openfl
@:keep
@:noCompletion
final class SwitchDeferredPreloader extends Preloader
{
	private var app:Application;
	private var screen:SwitchDownloadScreen;
	private var state:SwitchDownloadState;
	private var contentRoot:String;
	private var checkSignature:Bool;
	private var job:SwitchAssetsDownload = null;
	private var started:Bool = false;
	private var polling:Bool = false;
	private var restarting:Bool = false;
	private var restartAt:Float = 0;

	public function new(app:Application, screen:SwitchDownloadScreen, state:SwitchDownloadState, contentRoot:String,
			checkSignature:Bool)
	{
		super();

		this.app = app;
		this.screen = screen;
		this.state = state;
		this.contentRoot = contentRoot;
		this.checkSignature = checkSignature;
	}

	override public function load():Void
	{
		if (started)
			return;

		started = true;

		job = new SwitchAssetsDownload(state, contentRoot, checkSignature);
		job.start();
		addFrameListener();
	}

	private function addFrameListener():Void
	{
		if (polling)
			return;

		final stage = Lib.current.stage;

		if (stage == null)
			return;

		stage.addEventListener(Event.ENTER_FRAME, onFrame);
		polling = true;
	}

	private function removeFrameListener():Void
	{
		if (!polling)
			return;

		polling = false;

		final stage = Lib.current.stage;

		if (stage != null)
			stage.removeEventListener(Event.ENTER_FRAME, onFrame);
	}

	private function onFrame(event:Event):Void
	{
		// The worker never touches the display list, so the screen is attached
		// here once the worker has decided that something has to be done.
		if (state.showScreen)
		{
			if (screen.parent == null && Lib.current != null)
				Lib.current.addChild(screen);

			screen.update();
		}

		if (state.phase == Done)
		{
			if (SwitchDownloadConfig.restartRequired && state.installed)
				restartToFinish();
			else
				finish();
		}
		else if (state.phase == Prompt)
		{
			screen.enableInput(onConfirm, onCancel);
		}
		else if (state.phase == Failed)
		{
			removeFrameListener();
			screen.showError(state.error);
			screen.enableInput(onConfirm, onCancel);
		}
	}

	private function onConfirm():Void
	{
		if (state.phase == Prompt)
		{
			screen.disableInput();
			state.showScreen = true;
			job.startDownload(state.pendingSha256);
		}
		else
		{
			retry();
		}
	}

	private function onCancel():Void
	{
		if (state.phase == Prompt && SwitchDownloadConfig.optionalUpdate)
		{
			screen.disableInput();
			job.markSkipped();
		}
		else
		{
			exitApplication();
		}
	}

	private function finish():Void
	{
		removeFrameListener();
		screen.disableInput();

		if (screen.parent != null)
			screen.parent.removeChild(screen);

		// `init()` could not chdir into the content folder because it did not
		// exist yet, so the process still runs from the previous directory.
		// Relative asset paths must now resolve from `APP_CONTENT`.
		try
		{
			Sys.setCwd(contentRoot);
		}
		catch (e:Dynamic)
		{
			// The preloader resolves assets through applicationDirectory,
			// which is already absolute, so this is only a safety net.
		}

		// Continue with the real Lime preloader.
		super.load();
	}

	/**
		When `LIME_SWITCH_DOWNLOAD_ASSETS_RESTART` is defined, installing the
		assets does not continue into the app: the screen shows the notice for
		a moment and the process exits, returning to the homebrew menu. The
		next launch then starts with the freshly installed files.
	**/
	private function restartToFinish():Void
	{
		final now = haxe.Timer.stamp();

		if (!restarting)
		{
			restarting = true;
			restartAt = now + 5.0;
		}

		if (now < restartAt)
			return;

		removeFrameListener();
		screen.disableInput();
		lime.system.System.exit(0);
	}

	private function retry():Void
	{
		screen.disableInput();
		state.error = null;
		job.start();
		addFrameListener();
	}

	private function exitApplication():Void
	{
		lime.system.System.exit(1);
	}
}
#end

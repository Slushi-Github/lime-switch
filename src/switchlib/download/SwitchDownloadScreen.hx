package switchlib.download;

#if openfl
import haxe.crypto.Base64;
import lime.ui.Gamepad;
import lime.ui.GamepadButton;
import openfl.display.Bitmap;
import openfl.display.BitmapData;
import openfl.display.GradientType;
import openfl.display.Shape;
import openfl.display.Sprite;
import openfl.events.Event;
import openfl.events.KeyboardEvent;
import openfl.geom.ColorTransform;
import openfl.geom.Matrix;
import openfl.ui.Keyboard;
import openfl.utils.ByteArray;
#end

/**
	Full-screen download screen drawn with OpenFL before the normal preloader
	runs.

	It is added to `Lib.current` from `SwitchRootsLibrary.verifyContentRoot()`
	when `APP_CONTENT` is missing, and its `update()` method is called from
	`ENTER_FRAME` by `SwitchDeferredPreloader`. Text uses the baked bitmap font
	(see `SwitchBitmapFont`) because Lime/OpenFL have no default font on Switch
	and the project fonts live in the folder that is being downloaded.
**/
#if openfl
@:keep
@:noCompletion
final class SwitchDownloadScreen extends Sprite
{
	// Default, overridden from SwitchDownloadConfig.background at runtime.
	private static inline final BAR_BORDER_COLOR = 0x3A3A55;
	private static inline final BAR_BACKGROUND_COLOR = 0x1C1C2A;
	private static inline final BAR_SHINE_COLOR = 0xFFFFFF;
	private static inline final BAR_FILL_COLOR = 0x4C9BE8;

	private static inline final HINT_RETRY = "A: Retry";
	private static inline final HINT_EXIT = "B: Exit";

	private var state:SwitchDownloadState;

	private var background:Shape;
	private var logo:Bitmap;
	private var titleBitmap:Bitmap;
	private var messageBitmap:Bitmap;
	private var barBackground:Shape;
	private var barFill:Shape;
	private var barShine:Shape;
	private var statusBitmap:Bitmap;
	private var hintBitmap:Bitmap;

	private var screenWidth:Int = 1280;
	private var screenHeight:Int = 720;
	private var unit:Float = 1.0;

	private var titleSize:Float = 34;
	private var messageSize:Float = 26;
	private var statusSize:Float = 26;
	private var hintSize:Float = 22;

	private var barWidth:Float = 800;
	private var barHeight:Float = 18;
	private var barX:Float = 0;
	private var barY:Float = 0;
	private var fillWidth:Float = 0;
	private var shineWidth:Float = 0;
	private var laidOut:Bool = false;

	private var barGradient:Bitmap;
	private var gradientData:BitmapData;

	private var speedBytesPerSecond:Float = 0;
	private var lastSampleStamp:Float = -1;
	private var lastSampleBytes:Float = 0;
	private var lastSamplePhase:SwitchDownloadPhase = Idle;

	private var lastTitle:String = null;
	private var lastStatus:String = null;
	private var lastHint:String = null;
	private var lastPercent:Float = -1;
	private var lastTextStamp:Float = -1;
	private var lastPhase:SwitchDownloadPhase = Idle;

	private var retryHandler:Void->Void = null;
	private var exitHandler:Void->Void = null;
	private var inputEnabled:Bool = false;
	private var gamepads:Array<Gamepad> = [];

	public function new(state:SwitchDownloadState)
	{
		super();

		this.state = state;

		background = new Shape();
		addChild(background);

		logo = new Bitmap();
		logo.visible = false;
		logo.smoothing = true;
		addChild(logo);

		titleBitmap = new Bitmap();
		titleBitmap.smoothing = true;
		addChild(titleBitmap);

		messageBitmap = new Bitmap();
		messageBitmap.visible = false;
		messageBitmap.smoothing = true;
		addChild(messageBitmap);

		barBackground = new Shape();
		addChild(barBackground);

		barFill = new Shape();
		addChild(barFill);

		// The gradient is a real bitmap masked by the fill shape, instead of
		// `beginGradientFill`: the GL renderer on Switch does not paint
		// gradients inside `drawRoundRect` reliably.
		barGradient = new Bitmap();
		barGradient.mask = barFill;
		addChild(barGradient);

		barShine = new Shape();
		barShine.mask = barFill;
		barShine.visible = false;
		addChild(barShine);

		statusBitmap = new Bitmap();
		statusBitmap.smoothing = true;
		addChild(statusBitmap);

		hintBitmap = new Bitmap();
		hintBitmap.smoothing = true;
		addChild(hintBitmap);

		loadLogo();

		addEventListener(Event.ADDED_TO_STAGE, onAddedToStage);
		addEventListener(Event.REMOVED_FROM_STAGE, onRemovedFromStage);
	}

	/**
		Called once per frame while the download is in progress.
	**/
	public function update():Void
	{
		var width = 0;
		var height = 0;

		if (stage != null)
		{
			width = Std.int(stage.stageWidth);
			height = Std.int(stage.stageHeight);

			if (width <= 0 && stage.window != null)
				width = stage.window.width;

			if (height <= 0 && stage.window != null)
				height = stage.window.height;
		}

		if (width <= 0)
			width = screenWidth;

		if (height <= 0)
			height = screenHeight;

		if (!laidOut || width != screenWidth || height != screenHeight)
		{
			screenWidth = width;
			screenHeight = height;
			layout();
		}

		refresh();
	}

	public function showError(message:String):Void
	{
		state.error = message;
		refresh();
	}

	public function enableInput(onRetry:Void->Void, onExit:Void->Void):Void
	{
		retryHandler = onRetry;
		exitHandler = onExit;

		if (inputEnabled)
			return;

		inputEnabled = true;

		if (stage != null)
			stage.addEventListener(KeyboardEvent.KEY_DOWN, onKeyDown);

		Gamepad.onConnect.add(onGamepadConnect);

		for (id in Gamepad.devices.keys())
		{
			onGamepadConnect(Gamepad.devices.get(id));
		}
	}

	public function disableInput():Void
	{
		if (!inputEnabled)
			return;

		inputEnabled = false;

		if (stage != null)
			stage.removeEventListener(KeyboardEvent.KEY_DOWN, onKeyDown);

		Gamepad.onConnect.remove(onGamepadConnect);

		for (gamepad in gamepads)
		{
			gamepad.onButtonDown.remove(onGamepadButtonDown);
		}

		gamepads = [];
	}

	private function onAddedToStage(event:Event):Void
	{
		update();
	}

	private function onRemovedFromStage(event:Event):Void
	{
		disableInput();
	}

	private function loadLogo():Void
	{
		if (!SwitchDownloadConfig.hasLogo())
			return;

		try
		{
			final bytes = Base64.decode(SwitchDownloadConfig.logoBase64);
			final bitmapData = BitmapData.fromBytes(ByteArray.fromBytes(bytes));

			if (bitmapData != null && bitmapData.width > 0 && bitmapData.height > 0)
			{
				logo.bitmapData = bitmapData;
				logo.visible = true;
			}
		}
		catch (e:Dynamic)
		{
			// A broken logo must never block the download.
			logo.visible = false;
		}
	}

	private function layout():Void
	{
		unit = screenWidth / 1280.0;

		if (unit < 0.6)
			unit = 0.6;

		titleSize = 34 * unit;
		messageSize = 26 * unit;
		statusSize = 26 * unit;
		hintSize = 22 * unit;

		background.graphics.clear();
		background.graphics.beginFill(SwitchDownloadConfig.background);
		background.graphics.drawRect(0, 0, screenWidth, screenHeight);
		background.graphics.endFill();

		barWidth = Math.round(screenWidth * 0.6);
		barHeight = Math.max(12, 18 * unit);
		barX = Math.round((screenWidth - barWidth) / 2);

		shineWidth = barWidth * 0.26;
		buildShine();
		buildGradient();

		setBitmapText(titleBitmap, SwitchDownloadConfig.title, titleSize, SwitchDownloadConfig.textColor);
		lastTitle = SwitchDownloadConfig.title;

		if (SwitchDownloadConfig.hasMessage())
			setBitmapText(messageBitmap, SwitchDownloadConfig.message, messageSize, SwitchDownloadConfig.textColor);
		else
			clearBitmap(messageBitmap);

		lastStatus = null;
		lastHint = null;
		lastPercent = -1;
		lastTextStamp = -1;
		lastPhase = Idle;
		lastSampleStamp = -1;
		speedBytesPerSecond = 0;

		refresh();
		drawBarBackground();

		laidOut = true;
	}

	/**
		Builds a one-pixel-tall strip with the gradient and stretches it to the
		bar height. The strip covers the whole bar, so the fill reveals the
		colours instead of stretching them.
	**/
	private function buildGradient():Void
	{
		var colors = SwitchDownloadConfig.barColors;

		if (colors == null || colors.length < 2)
			colors = [0x4C9BE8, 0x4C9BE8];

		final width = Std.int(Math.max(2, barWidth - 4));
		final segments = colors.length - 1;
		final data = new BitmapData(width, 1, true, 0xFF000000);

		for (x in 0...width)
		{
			final t = (x / (width - 1)) * segments;
			final index = Std.int(Math.min(Math.floor(t), segments - 1));
			final fraction = t - index;
			final from = colors[index];
			final to = colors[index + 1];

			final r = Std.int(((from >> 16) & 0xFF) * (1 - fraction) + ((to >> 16) & 0xFF) * fraction);
			final g = Std.int(((from >> 8) & 0xFF) * (1 - fraction) + ((to >> 8) & 0xFF) * fraction);
			final b = Std.int((from & 0xFF) * (1 - fraction) + (to & 0xFF) * fraction);

			data.setPixel32(x, 0, 0xFF000000 | (r << 16) | (g << 8) | b);
		}

		if (gradientData != null)
			gradientData.dispose();

		gradientData = data;
		barGradient.bitmapData = data;
		barGradient.smoothing = true;
		barGradient.scaleY = barHeight - 4;
	}

	/**
		The moving highlight is a white gradient clipped to the filled part of
		the bar, the same idea as the Windows progress bar animation.
	**/
	private function buildShine():Void
	{
		final height = barHeight - 4;
		final matrix = new Matrix();
		matrix.createGradientBox(shineWidth, height, 0);

		barShine.graphics.clear();
		barShine.graphics.beginGradientFill(GradientType.LINEAR, [BAR_SHINE_COLOR, BAR_SHINE_COLOR, BAR_SHINE_COLOR], [0.0, 0.5, 0.0],
			[0, 128, 255], matrix);
		barShine.graphics.drawRect(0, 0, shineWidth, height);
		barShine.graphics.endFill();
	}

	private function refresh():Void
	{
		final now = haxe.Timer.stamp();
		var phase = state.phase;
		var status:String;
		var hint:String;
		var percent:Float = 0;
		var indeterminate:Bool = false;

		updateSpeed(now, phase);

		if (phase == Checking)
		{
			status = "Checking for updates...";
			indeterminate = true;
		}
		else if (phase == Connecting)
		{
			status = "Connecting...";
			indeterminate = true;
		}
		else if (phase == Downloading)
		{
			if (state.total > 0)
			{
				percent = state.downloaded / state.total;

				if (percent > 1)
					percent = 1;

				status = "Downloading... " + percentText(percent) + "  (" + formatBytes(state.downloaded) + " / "
					+ formatBytes(state.total) + ")" + etaSuffix(state.total - state.downloaded);
			}
			else
			{
				indeterminate = true;
				status = "Downloading... " + formatBytes(state.downloaded);
			}
		}
		else if (phase == Extracting)
		{
			if (state.totalBytes > 0)
			{
				percent = state.extractedBytes / state.totalBytes;

				if (percent > 1)
					percent = 1;
			}
			else if (state.totalFiles > 0)
			{
				percent = state.extractedFiles / state.totalFiles;
			}

			status = "Extracting... " + percentText(percent) + "  (" + state.extractedFiles + "/" + state.totalFiles + ")"
				+ etaSuffix(state.totalBytes - state.extractedBytes);
		}
		else if (phase == Done)
		{
			percent = 1;

			if (SwitchDownloadConfig.restartRequired && state.installed)
				status = "Assets installed. Restart the app to finish.";
			else
				status = "Ready, starting...";
		}
		else if (phase == Prompt)
		{
			var version = (state.promptVersion != null) ? state.promptVersion : "";

			status = (version != "") ? 'Version $version has new resources.' : "New resources are available.";
			indeterminate = true;
		}
		else if (phase == Failed)
		{
			status = state.error != null ? state.error : "Unknown error";
		}
		else
		{
			status = "Preparing...";
			indeterminate = true;
		}

		if (phase == Prompt)
			hint = SwitchDownloadConfig.optionalUpdate ? "A: Update      B: Skip" : "A: Update      B: Exit";
		else if (phase == Failed)
			hint = HINT_RETRY + "      " + HINT_EXIT;
		else if (phase == Done && SwitchDownloadConfig.restartRequired && state.installed)
			hint = "Returning to the homebrew menu...";
		else
			hint = "Do not turn off the console.";

		var titleText = SwitchDownloadConfig.title;

		if (phase == Prompt)
			titleText = SwitchDownloadConfig.optionalUpdate ? "Update available" : "Update required";

		if (titleText != lastTitle)
		{
			setBitmapText(titleBitmap, titleText, titleSize, SwitchDownloadConfig.textColor);
			lastTitle = titleText;
		}

		final statusColor = (phase == Failed) ? SwitchDownloadConfig.errorColor : SwitchDownloadConfig.textColor;

		// Rebuilding a `BitmapData` per frame is expensive it's not necessary, so text
		// is refreshed at most ~12 times per second, or immediately when the
		// phase changes.
		final textDue = (phase != lastPhase) || (now - lastTextStamp >= 0.08);

		if (textDue)
		{
			lastTextStamp = now;
			lastPhase = phase;
		}

		if (textDue && status != lastStatus)
		{
			setBitmapText(statusBitmap, status, statusSize, statusColor);
			lastStatus = status;
		}

		if (textDue && hint != lastHint)
		{
			setBitmapText(hintBitmap, hint, hintSize, phase == Failed ? SwitchDownloadConfig.errorColor : SwitchDownloadConfig.textColor);
			lastHint = hint;
		}

		layoutText();

		barGradient.x = barX + 2;
		barGradient.y = barY + 2;

		if (indeterminate)
		{
			fillWidth = (barWidth - 4) * 0.22;

			final fraction = (now * 0.45) % 1.0;
			final travel = (barWidth - 4) - fillWidth;
			barFill.x = barX + 2 + fraction * travel;
			barFill.y = barY + 2;
		}
		else
		{
			fillWidth = (barWidth - 4) * percent;
			barFill.x = barX + 2;
			barFill.y = barY + 2;
		}

		if (percent != lastPercent || indeterminate)
		{
			lastPercent = percent;
			drawFill(fillWidth);
		}

		updateShine(now, phase);
	}

	/**
		Samples the transfer rate and smooths it, so the remaining time does
		not jump around. A fresh phase restarts the measurement.
	**/
	private function updateSpeed(now:Float, phase:SwitchDownloadPhase):Void
	{
		if (phase != Downloading && phase != Extracting)
		{
			lastSampleStamp = -1;
			speedBytesPerSecond = 0;
			return;
		}

		final bytes = (phase == Extracting) ? state.extractedBytes : state.downloaded;

		if (phase != lastSamplePhase || lastSampleStamp < 0)
		{
			lastSamplePhase = phase;
			lastSampleStamp = now;
			lastSampleBytes = bytes;
			speedBytesPerSecond = 0;
			return;
		}

		final elapsed = now - lastSampleStamp;

		if (elapsed < 0.35)
			return;

		var instant = (bytes - lastSampleBytes) / elapsed;

		if (instant < 0)
			instant = 0;

		speedBytesPerSecond = (speedBytesPerSecond <= 0) ? instant : (speedBytesPerSecond * 0.7 + instant * 0.3);

		lastSampleStamp = now;
		lastSampleBytes = bytes;
	}

	/**
		Returns " - 2:14 left" when a rate is known, or an empty string.
	**/
	private function etaSuffix(remaining:Float):String
	{
		if (speedBytesPerSecond <= 1 || remaining <= 0 || remaining != remaining)
			return "";

		var seconds = remaining / speedBytesPerSecond;

		if (seconds > 359999)
			seconds = 359999;

		// Below a second and a half the estimate is noise.
		if (seconds < 1.5)
			return "";

		return " - " + formatDuration(seconds) + " left";
	}

	private function updateShine(now:Float, phase:SwitchDownloadPhase):Void
	{
		if (fillWidth <= 1)
		{
			barShine.visible = false;
			return;
		}

		barShine.visible = true;
		barShine.y = barY + 2;

		final travel = fillWidth + shineWidth;
		final fraction = (now * 0.55) % 1.0;
		barShine.x = barX + 2 - shineWidth + fraction * travel;
	}

	private function layoutText():Void
	{
		var y = Math.round(screenHeight * 0.16);

		if (logo.visible && logo.bitmapData != null)
		{
			final maxWidth = screenWidth * 0.35;
			final maxHeight = screenHeight * 0.18;
			final factor = Math.min(1.0, Math.min(maxWidth / logo.bitmapData.width, maxHeight / logo.bitmapData.height));

			logo.scaleX = factor;
			logo.scaleY = factor;
			logo.x = Math.round((screenWidth - logo.bitmapData.width * factor) / 2);
			logo.y = y;
			y += Math.round(logo.bitmapData.height * factor + screenHeight * 0.035);
		}

		y = placeCentered(titleBitmap, y);
		y += Math.round(screenHeight * 0.02);

		if (messageBitmap.visible)
			y = placeCentered(messageBitmap, y) + Math.round(screenHeight * 0.025);

		barY = y + Math.round(screenHeight * 0.07);

		var statusY = Math.round(barY + barHeight + screenHeight * 0.045);
		placeCentered(statusBitmap, statusY);

		if (hintBitmap.visible && hintBitmap.bitmapData != null)
		{
			hintBitmap.x = Math.round((screenWidth - hintWidth()) / 2);
			hintBitmap.y = Math.round(screenHeight - hintHeight() - screenHeight * 0.06);
		}
	}

	private function drawBarBackground():Void
	{
		final radius = barHeight / 2;

		barBackground.graphics.clear();
		barBackground.graphics.lineStyle(Math.max(1, 2 * unit), BAR_BORDER_COLOR);
		barBackground.graphics.beginFill(BAR_BACKGROUND_COLOR);
		barBackground.graphics.drawRoundRect(barX, barY, barWidth, barHeight, radius);
		barBackground.graphics.endFill();
	}

	private function drawFill(width:Float):Void
	{
		final height = barHeight - 4;
		final radius = height / 2;

		if (width < radius * 2)
			width = radius * 2;

		if (width > barWidth - 4)
			width = barWidth - 4;

		// `barFill` is only the mask; the colour comes from `barGradient`.
		barFill.graphics.clear();
		barFill.graphics.beginFill(BAR_FILL_COLOR);
		barFill.graphics.drawRoundRect(0, 0, width, height, radius);
		barFill.graphics.endFill();
	}

	private function hintWidth():Float
	{
		if (hintBitmap.bitmapData == null)
			return 0;

		return hintBitmap.bitmapData.width * hintBitmap.scaleX;
	}

	private function hintHeight():Float
	{
		if (hintBitmap.bitmapData == null)
			return 0;

		return hintBitmap.bitmapData.height * hintBitmap.scaleY;
	}

	private function placeCentered(bitmap:Bitmap, y:Int):Int
	{
		if (!bitmap.visible || bitmap.bitmapData == null)
			return y;

		var width = bitmap.bitmapData.width * bitmap.scaleX;
		var height = bitmap.bitmapData.height * bitmap.scaleY;

		// Clamp to screen width with small margins.
		final maxW = screenWidth * 0.94;

		if (width > maxW)
		{
			final ratio = maxW / width;
			bitmap.scaleX *= ratio;
			bitmap.scaleY *= ratio;
			width = maxW;
			height *= ratio;
		}

		bitmap.x = Math.round((screenWidth - width) / 2);
		bitmap.y = y;
		return y + Math.round(height);
	}

	private function setBitmapText(bitmap:Bitmap, text:String, size:Float, color:Int):Void
	{
		if (text == null || text == "")
		{
			clearBitmap(bitmap);
			return;
		}

		// Wrap long text to fit screen width.
		final maxChars = Std.int((screenWidth * 0.9) / (SwitchBitmapFont.CELL_WIDTH * size / SwitchBitmapFont.BASE_SIZE));
		final wrapped = wrap(text, Std.int(Math.max(8, maxChars)));

		final data = SwitchBitmapFont.render(wrapped);

		if (bitmap.bitmapData != null)
			bitmap.bitmapData.dispose();

		bitmap.bitmapData = data;
		bitmap.visible = true;
		bitmap.smoothing = true;
		bitmap.scaleX = bitmap.scaleY = size / SwitchBitmapFont.BASE_SIZE;
		bitmap.transform.colorTransform = new ColorTransform(((color >> 16) & 0xFF) / 255.0, ((color >> 8) & 0xFF) / 255.0,
			(color & 0xFF) / 255.0, 1);
	}

	private function clearBitmap(bitmap:Bitmap):Void
	{
		bitmap.visible = false;

		if (bitmap.bitmapData != null)
		{
			bitmap.bitmapData.dispose();
			bitmap.bitmapData = null;
		}
	}

	private function onKeyDown(event:KeyboardEvent):Void
	{
		if (!inputEnabled)
			return;

		if (event.keyCode == Keyboard.ENTER || event.keyCode == Keyboard.SPACE)
			retry();
		else if (event.keyCode == Keyboard.ESCAPE)
			exit();
	}

	private function onGamepadConnect(gamepad:Gamepad):Void
	{
		if (gamepad == null || gamepads.indexOf(gamepad) >= 0)
			return;

		gamepads.push(gamepad);
		gamepad.onButtonDown.add(onGamepadButtonDown);
	}

	private function onGamepadButtonDown(button:GamepadButton):Void
	{
		if (!inputEnabled)
			return;

		// SDL keeps the Xbox layout on Switch, so `GamepadButton.A` is the
		// bottom button and `GamepadButton.B` the right one. On a Nintendo
		// controller the right button is labelled A and the bottom one B, so
		// they have to be swapped to match what the screen says.
		if (button == GamepadButton.B)
			retry();
		else if (button == GamepadButton.A)
			exit();
	}

	private function retry():Void
	{
		if (retryHandler != null)
			retryHandler();
	}

	private function exit():Void
	{
		if (exitHandler != null)
			exitHandler();
	}

	private static function percentText(value:Float):String
	{
		final percent = Math.round(value * 100);
		return Std.string(percent) + "%";
	}

	private static function formatDuration(seconds:Float):String
	{
		final total = Std.int(seconds + 0.5);
		final hours = Std.int(total / 3600);
		final minutes = Std.int((total % 3600) / 60);
		final rest = total % 60;

		if (hours > 0)
			return hours + ":" + pad(minutes) + ":" + pad(rest);

		return minutes + ":" + pad(rest);
	}

	private static function pad(value:Int):String
	{
		return (value < 10) ? "0" + value : Std.string(value);
	}

	private static function formatBytes(bytes:Float):String
	{
		if (bytes >= 1024.0 * 1024.0 * 1024.0)
			return decimal(bytes / (1024.0 * 1024.0 * 1024.0)) + " GB";

		if (bytes >= 1024.0 * 1024.0)
			return decimal(bytes / (1024.0 * 1024.0)) + " MB";

		if (bytes >= 1024.0)
			return decimal(bytes / 1024.0) + " KB";

		return Std.string(Std.int(bytes)) + " B";
	}

	private static function decimal(value:Float):String
	{
		final rounded = Math.round(value * 10) / 10;

		if (rounded == Math.floor(rounded))
			return Std.string(Std.int(rounded));

		return Std.string(rounded);
	}

	private static function wrap(text:String, maxChars:Int):String
	{
		if (maxChars < 8)
			maxChars = 8;

		final lines = new Array<String>();

		for (paragraph in text.split("\n"))
		{
			var line = "";

			for (word in paragraph.split(" "))
			{
				if (line.length == 0)
				{
					line = word;
				}
				else if (line.length + 1 + word.length <= maxChars)
				{
					line += " " + word;
				}
				else
				{
					lines.push(line);
					line = word;
				}
			}

			lines.push(line);
		}

		return lines.join("\n");
	}
}
#end

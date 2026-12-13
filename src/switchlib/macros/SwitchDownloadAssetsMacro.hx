package switchlib.macros;

#if macro
import haxe.crypto.Base64;
import haxe.io.Path;
import haxe.macro.Context;
import haxe.macro.Expr;
import StringTools;
import sys.FileSystem;
import sys.io.File;
#end

/**
	Bakes the `LIME_SWITCH_DOWNLOAD_ASSETS_*` defines into
	`switchlib.download.SwitchDownloadConfig`.

	Only `LIME_SWITCH_DOWNLOAD_ASSETS_URL` is required. The rest are optional:
	`_TITLE`, `_MESSAGE`, `_LOGO`, `_SHA256`. `_LOGO` is a path to an image
	(relative to the project root) that is embedded in the NRO, because the
	normal asset folder is exactly what is missing when the screen is shown.
**/
@:noCompletion
final class SwitchDownloadAssetsMacro
{
	public static macro function getUrl():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_URL", null);
	}

	public static macro function getTitle():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_TITLE", "Downloading assets");
	}

	public static macro function getMessage():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_MESSAGE", null);
	}

	public static macro function getSha256():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_SHA256", null);
	}

	public static macro function getLogoBase64():Expr
	{
		return fileBase64("LIME_SWITCH_DOWNLOAD_ASSETS_LOGO");
	}

	/**
		Embeds the bitmap font atlas (`assets/ATLAS_PNG.txt`) as a string.

		The file lives next to the library, not in the project, so a
		`--resource` entry cannot point at it: Haxe resolves those paths
		relative to the project working directory. Reading it here, relative
		to the file that calls the macro, keeps the atlas working for both a
		`haxelib dev` checkout and an installed copy.
	**/
	public static macro function getAtlas():Expr
	{
		final pos = Context.currentPos();
		final source = Context.getPosInfos(pos).file;
		final path = Path.normalize(Path.directory(source) + "/../../../assets/ATLAS_PNG.txt");

		if (!FileSystem.exists(path))
		{
			Context.fatalError('lime-switch: font atlas not found at "$path" (called from $source).', pos);
		}

		// Trim to remove trailing newline from the asset file; Base64.decode
		// does not ignore whitespace and would fail on the literal \n.
		return macro $v{StringTools.trim(File.getContent(path))};
	}

	public static macro function getBarColors():Expr
	{
		return colorsDefine("LIME_SWITCH_DOWNLOAD_ASSETS_BAR_COLORS", [0x35D0F0, 0x4C9BE8, 0x8E5CF0, 0xC65CE8]);
	}

	public static macro function getSignatureUrl():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_URL", null);
	}

	public static macro function getSignatureFile():Expr
	{
		return stringDefine("LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_FILE", "assets.sha256");
	}

	/**
		When this define is present, an available update can be skipped. Without
		it the update is mandatory: the screen only offers to install it.
	**/
	public static macro function isOptional():Expr
	{
		return macro $v{Context.defined("LIME_SWITCH_DOWNLOAD_ASSETS_OPTIONAL")};
	}

	/**
		When this define is present, the app does not continue after installing
		the assets: the screen shows a short notice and the app exits back to
		the homebrew menu, so the next launch uses the freshly installed files.
	**/
	public static macro function requiresRestart():Expr
	{
		return macro $v{Context.defined("LIME_SWITCH_DOWNLOAD_ASSETS_RESTART")};
	}

	public static macro function getBackground():Expr
	{
		return colorDefine("LIME_SWITCH_DOWNLOAD_ASSETS_BACKGROUND", 0x101018);
	}

	public static macro function getTextColor():Expr
	{
		return colorDefine("LIME_SWITCH_DOWNLOAD_ASSETS_TEXT_COLOR", 0xFFFFFF);
	}

	public static macro function getErrorColor():Expr
	{
		return colorDefine("LIME_SWITCH_DOWNLOAD_ASSETS_ERROR_COLOR", 0xFF6B6B);
	}

	#if macro
	private static function stringDefine(name:String, fallback:String):Expr
	{
		var value = Context.definedValue(name);

		if (value == null || value == "")
			value = fallback;

		return macro $v{value};
	}

	/**
		Parses a comma-separated list of hex colours (`0x35D0F0`, `#4C9BE8`,
		...). Fewer than two colours fall back to the default gradient.
	**/
	/**
		Parses a single hex colour for the background.
	**/
	private static function colorDefine(name:String, fallback:Int):Expr
	{
		final value = Context.definedValue(name);

		if (value == null || StringTools.trim(value) == "")
			return macro $v{fallback};

		var text = StringTools.trim(value);

		if (StringTools.startsWith(text, "#"))
			text = text.substr(1);

		if (StringTools.startsWith(text.toLowerCase(), "0x"))
			text = text.substr(2);

		final parsed = Std.parseInt("0x" + text);

		if (parsed == null)
		{
			Context.fatalError('lime-switch: define $name has an invalid colour "$value". '
				+ "Use a hex value such as 0x101018 or #101018.", Context.currentPos());
		}

		return macro $v{parsed & 0xFFFFFF};
	}

	private static function colorsDefine(name:String, fallback:Array<Int>):Expr
	{
		final value = Context.definedValue(name);

		if (value == null || StringTools.trim(value) == "")
			return macro $v{fallback};

		final colors = new Array<Int>();

		for (part in value.split(","))
		{
			var text = StringTools.trim(part);

			if (text == "")
				continue;

			if (StringTools.startsWith(text, "#"))
				text = text.substr(1);

			if (StringTools.startsWith(text.toLowerCase(), "0x"))
				text = text.substr(2);

			final parsed = Std.parseInt("0x" + text);

			if (parsed == null)
			{
				Context.fatalError('lime-switch: define $name has an invalid colour "$part". '
					+ "Use hex values such as 0x35D0F0 or #35D0F0, separated by commas.", Context.currentPos());
			}

			colors.push(parsed & 0xFFFFFF);
		}

		if (colors.length < 2)
			return macro $v{fallback};

		return macro $v{colors};
	}

	private static function fileBase64(name:String):Expr
	{
		var path = Context.definedValue(name);

		if (path == null || path == "")
			return macro null;

		path = StringTools.trim(path);

		var resolved = path;

		if (!isAbsolute(resolved))
			resolved = Sys.getCwd() + "/" + resolved;

		if (!FileSystem.exists(resolved))
		{
			Context.fatalError('lime-switch: define $name points to "$path", but that file does not exist '
				+ '(paths are relative to the project root).',
				Context.currentPos());
		}

		final bytes = File.getBytes(resolved);

		if (bytes.length == 0)
			Context.fatalError('lime-switch: define $name points to "$path", but the file is empty.', Context.currentPos());

		return macro $v{Base64.encode(bytes)};
	}

	private static function isAbsolute(path:String):Bool
	{
		if (StringTools.startsWith(path, "/"))
			return true;

		if (path.length >= 2 && path.charAt(1) == ":")
			return true;

		return false;
	}
	#end
}

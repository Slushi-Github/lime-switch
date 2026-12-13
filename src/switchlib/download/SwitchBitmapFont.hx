package switchlib.download;

#if openfl
import haxe.crypto.Base64;
import openfl.display.BitmapData;
import openfl.geom.Point;
import openfl.geom.Rectangle;
import openfl.utils.ByteArray;
#end

/**
	A small monospaced font baked into the library.
**/
@:keep
@:noCompletion
final class SwitchBitmapFont
{
	public static inline final FIRST_CHAR = 32;
	public static inline final LAST_CHAR = 255;

	/** 
	 * Font size, in pixels, the atlas was rasterised at. 
	 */
	public static inline final BASE_SIZE = 24.0;

	/** 
	 * Size of one glyph cell in the atlas. 
	 */
	public static inline final CELL_WIDTH = 15;
	public static inline final CELL_HEIGHT = 30;

	// Glyphs that are not part of the contiguous 32..255 range.
	private static final EXTRA_CODES = [0x2026, 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x20AC];

	private static inline final EXTRA_BASE = 224; // LAST_CHAR - FIRST_CHAR + 1

	#if openfl
	// Embedded at compile time by the macro, relative to this file. The atlas
	// is part of the library, so it cannot be passed through `--resource`.
	private static final ATLAS_PNG = switchlib.macros.SwitchDownloadAssetsMacro.getAtlas();

	private static var atlas:BitmapData = null;
	private static var atlasFailed:Bool = false;

	/**
		Height of one line of text at `size`.
	**/
	public static function lineHeight(size:Float):Float
	{
		return CELL_HEIGHT * size / BASE_SIZE;
	}

	/**
		Measures `text` at `size`, in layout pixels.
	**/
	public static function measure(text:String, size:Float):{width:Float, height:Float}
	{
		final lines = text.split("\n");
		var longest = 1;

		for (line in lines)
		{
			if (line.length > longest)
				longest = line.length;
		}

		final ratio = size / BASE_SIZE;

		return {
			width: longest * CELL_WIDTH * ratio,
			height: lines.length * CELL_HEIGHT * ratio
		};
	}

	/**
		Renders `text` at the atlas size. The caller scales the resulting
		bitmap (with `smoothing`) and tints it with a `ColorTransform`.
	**/
	public static function render(text:String):BitmapData
	{
		final lines = text.split("\n");
		var longest = 1;

		for (line in lines)
		{
			if (line.length > longest)
				longest = line.length;
		}

		final width = Std.int(Math.max(1, longest * CELL_WIDTH));
		final height = Std.int(Math.max(1, lines.length * CELL_HEIGHT));
		final bitmap = new BitmapData(width, height, true, 0x00000000);
		final source = getAtlas();

		if (source == null)
		{
			// The atlas could not be decoded. Show solid blocks instead of
			// nothing, so a broken font is obvious on screen.
			bitmap.fillRect(new Rectangle(0, 0, width, height), 0xFFFFFFFF);
			return bitmap;
		}

		final clip = new Rectangle(0, 0, CELL_WIDTH, CELL_HEIGHT);
		final point = new Point(0, 0);

		for (lineIndex in 0...lines.length)
		{
			final line = lines[lineIndex];
			// Each line is centred on its own, so wrapped paragraphs keep a
			// clean look instead of looking left-aligned inside a block.
			final pad = Std.int((longest - line.length) / 2);

			for (charIndex in 0...line.length)
			{
				clip.x = indexFor(line.charCodeAt(charIndex)) * CELL_WIDTH;
				point.x = (charIndex + pad) * CELL_WIDTH;
				point.y = lineIndex * CELL_HEIGHT;

				bitmap.copyPixels(source, clip, point);
			}
		}

		return bitmap;
	}

	/**
		Maps a character to its cell in the atlas. Unknown characters fall
		back to '?'.
	**/
	private static function indexFor(code:Int):Int
	{
		if (code >= FIRST_CHAR && code <= LAST_CHAR)
			return code - FIRST_CHAR;

		final extra = EXTRA_CODES.indexOf(code);

		if (extra >= 0)
			return EXTRA_BASE + extra;

		return 63 - FIRST_CHAR; // '?'
	}

	private static function getAtlas():BitmapData
	{
		if (atlas != null || atlasFailed)
			return atlas;

		try
		{
			final bytes = Base64.decode(ATLAS_PNG);
			final decoded = BitmapData.fromBytes(ByteArray.fromBytes(bytes));

			if (decoded == null || decoded.width <= 0 || decoded.height <= 0)
				throw "empty bitmap";

			atlas = decoded;
		}
		catch (e:Dynamic)
		{
			atlasFailed = true;

			#if (switch && cpp)
			Sys.println("[lime-switch/downloadScreen/font] atlas decode failed: " + Std.string(e));
			#end
		}

		return atlas;
	}
	#end
}

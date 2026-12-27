import haxe.io.Path;
import lime.graphics.Image;
import lime.graphics.ImageFileFormat;
import sys.FileSystem;
import sys.io.File;
import sys.io.Process;

/**
	Converts a project icon into the 256x256 JPEG the Switch NRO needs.

	This runs as its own Neko process instead of inside Lime's `tools.n`
	because the haxelib build of the tools is compiled with `optional-cffi`:
	there `lime.system.CFFI` loads `lime.ndll` lazily by name only, and when
	the process did not start inside an ndll directory (or `LD_LIBRARY_PATH`
	does not cover it) the load fails without the fallback that searches
	`ndll/<platform>` through `haxelib path lime`. That made every icon
	conversion fail with "Failed to load library : lime.ndll" even though
	the haxelib release ships the ndll.

	This helper is compiled without `optional-cffi`, so `CFFI` keeps its
	fallback, and lime-switch starts it with the ndll platform directory as
	the working directory, so `lime.ndll` loads by name on every platform.
**/
class IconConverter
{
	static inline final SIZE = 256;

	static function main()
	{
		final args = Sys.args();

		if (args.length < 2)
		{
			Sys.exit(2);
		}

		final source = args[0];
		final jpgPath = args[1];
		final extension = Path.extension(source).toLowerCase();
		var image:Image = null;

		if (extension == "svg")
		{
			image = rasterizeSVG(source);
		}
		else
		{
			image = Image.fromFile(source);
		}

		if (image == null)
		{
			Sys.exit(3);
		}

		if (image.width != SIZE || image.height != SIZE)
		{
			image.resize(SIZE, SIZE);
		}

		final bytes = image.encode(ImageFileFormat.JPEG, 100);

		if (bytes == null)
		{
			Sys.exit(4);
		}

		File.saveBytes(jpgPath, bytes);
	}

	/**
		Lime's own SVG rasterizer: `svg.n process <input> <width> <height>
		<output>`. The ndll directory this process starts in is inside the
		active Lime, so the root two levels up holds `svg.n`.
	**/
	static function rasterizeSVG(source:String):Image
	{
		var limeRoot = Sys.args().length > 2 ? Sys.args()[2] : findLimeRoot();

		if (limeRoot == null || limeRoot == "" || !FileSystem.exists(limeRoot + "/svg.n"))
		{
			limeRoot = findLimeRoot();
		}

		if (limeRoot == null)
		{
			return null;
		}

		final temp = getTemporaryFile(".png");
		final sized = sizeFromViewBox(source);
		final input = sized != null ? sized : source;
		var image:Image = null;

		try
		{
			// `sys.io.Process` passes each argument as its own argv entry,
			// so paths with spaces survive.
			final process = new Process("neko", [limeRoot + "/svg.n", "process", input, Std.string(SIZE), Std.string(SIZE), temp]);
			final exitCode = process.exitCode();
			process.close();

			if (exitCode == 0 && FileSystem.exists(temp))
			{
				image = Image.fromFile(temp);
			}
		}
		catch (e:Dynamic) {}

		deleteFile(temp);
		deleteFile(sized);

		return image;
	}

	/**
		An SVG sized only by its viewBox is drawn by svg.n at a default size,
		so most of the icon lands outside the image. Rasterize a copy given
		the viewBox's width and height instead (as Lime's ImageHelper does).
	**/
	static function sizeFromViewBox(source:String):String
	{
		try
		{
			final xml = Xml.parse(File.getContent(source));
			final root = xml.firstElement();

			if (root == null || root.get("width") != null || root.get("height") != null)
			{
				return null;
			}

			final viewBox = root.get("viewBox");

			if (viewBox == null)
			{
				return null;
			}

			final values = [for (value in ~/[\s,]+/g.split(StringTools.trim(viewBox))) Std.parseFloat(value)];

			if (values.length != 4 || Math.isNaN(values[2]) || Math.isNaN(values[3]) || values[2] <= 0 || values[3] <= 0)
			{
				return null;
			}

			root.set("width", Std.string(values[2]));
			root.set("height", Std.string(values[3]));

			final temp = getTemporaryFile(".svg");
			File.saveContent(temp, xml.toString());
			return temp;
		}
		catch (e:Dynamic)
		{
			return null;
		}
	}

	static function findLimeRoot():String
	{
		// The working directory is Lime's ndll/<platform> directory.
		final cwd = Path.addTrailingSlash(Sys.getCwd());
		final parent = Path.directory(Path.removeTrailingSlashes(cwd));

		if (parent == "" || parent == cwd)
		{
			return null;
		}

		final root = Path.directory(parent);

		if (root == "" || !FileSystem.exists(root + "/svg.n"))
		{
			return null;
		}

		return root;
	}

	static function getTemporaryFile(extension:String):String
	{
		final directory = Sys.getEnv("TMPDIR") != null && Sys.getEnv("TMPDIR") != "" ? Path.addTrailingSlash(Sys.getEnv("TMPDIR")) : "";
		return directory + "lime-switch-icon-" + Std.random(100000000) + extension;
	}

	static function deleteFile(path:String):Void
	{
		if (path != null && FileSystem.exists(path))
		{
			try
			{
				FileSystem.deleteFile(path);
			}
			catch (e:Dynamic) {}
		}
	}
}

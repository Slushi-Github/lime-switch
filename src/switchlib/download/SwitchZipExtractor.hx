package switchlib.download;

import haxe.io.Bytes;
import haxe.io.Eof;
import haxe.io.Path;
import sys.FileSystem;
import sys.io.File;
import sys.io.FileInput;
import sys.io.FileSeek;

typedef SwitchZipProgress = (extractedBytes:Float, extractedFiles:Int, totalBytes:Float, totalFiles:Int) -> Void;

private typedef SwitchZipEntry = {
	var name:String;
	var method:Int;
	var flags:Int;
	var crc:Int;
	var compressedSize:Float;
	var uncompressedSize:Float;
	var localOffset:Float;
	var isDirectory:Bool;
}

/**
	Streaming ZIP extractor built on top of `SwitchInflate`.

	The central directory is read first so the total size is known, then each
	entry is extracted by seeking to its local header. Only one entry is held
	in memory at a time (actually none: compressed data is streamed straight
	from the file through the inflater), which matters because the assets
	archive is several hundred megabytes.

	The archive is expected to contain the contents of `APP_CONTENT`. When
	every entry lives under a single top-level folder, that folder is stripped
	so the caller can rename the extraction folder to `APP_CONTENT` directly.
**/
@:keep
@:noCompletion
final class SwitchZipExtractor
{
	private static inline final EOCD_SIGNATURE = 0x06054B50;
	private static inline final ZIP64_EOCD_SIGNATURE = 0x06064B50;
	private static inline final ZIP64_LOCATOR_SIGNATURE = 0x07064B50;
	private static inline final CENTRAL_SIGNATURE = 0x02014B50;
	private static inline final LOCAL_SIGNATURE = 0x04034B50;
	private static inline final COPY_BUFFER_SIZE = 0x10000;

	/**
		Extracts `zipPath` into `destination`.
	**/
	public static function extract(zipPath:String, destination:String, onProgress:SwitchZipProgress = null):Void
	{
		if (!FileSystem.exists(zipPath))
			throw 'ZIP file "$zipPath" does not exist';

		ensureDirectory(destination);

		final file = File.read(zipPath);

		try
		{
			final entries = readCentralDirectory(file, zipPath);
			final rootPrefix = detectRootPrefix(entries);
			var totalBytes:Float = 0;
			var totalFiles = 0;

			for (entry in entries)
			{
				if (entry.isDirectory)
					continue;

				totalBytes += entry.uncompressedSize;
				totalFiles++;
			}

			var extractedBytes:Float = 0;
			var extractedFiles = 0;

			if (onProgress != null)
				onProgress(0, 0, totalBytes, totalFiles);

			for (entry in entries)
			{
				if (entry.isDirectory)
					continue;

				var name = normalizeName(entry.name);

				if (rootPrefix.length > 0 && StringTools.startsWith(name, rootPrefix))
					name = name.substr(rootPrefix.length);

				final relative = sanitize(name);

				if (relative.length == 0)
					continue;

				extractEntry(file, entry, destination + "/" + relative);

				extractedBytes += entry.uncompressedSize;
				extractedFiles++;

				if (onProgress != null)
					onProgress(extractedBytes, extractedFiles, totalBytes, totalFiles);
			}
		}
		catch (e:Dynamic)
		{
			file.close();
			throw e;
		}

		file.close();
	}

	private static function extractEntry(file:FileInput, entry:SwitchZipEntry, targetPath:String):Void
	{
		file.seek(Std.int(entry.localOffset), SeekBegin);

		if (readU32(file) != LOCAL_SIGNATURE)
			throw 'Invalid local header for "${entry.name}"';

		readU16(file); // version needed
		readU16(file); // flags
		final method = readU16(file);
		readU16(file); // modification time
		readU16(file); // modification date
		readU32(file); // CRC (taken from the central directory)
		readU32(file); // compressed size (taken from the central directory)
		readU32(file); // uncompressed size (taken from the central directory)

		final nameLength = readU16(file);
		final extraLength = readU16(file);
		final dataStart = Std.int(entry.localOffset) + 30 + nameLength + extraLength;

		file.seek(dataStart, SeekBegin);

		ensureDirectory(Path.directory(targetPath));

		var output = new SwitchCountingOutput(File.write(targetPath, true));

		try
		{
			switch (method)
			{
				case 0:
					copyStored(file, output, entry.compressedSize);
				case 8:
					final limited = new SwitchLimitedInput(file, Std.int(entry.compressedSize));
					final inflate = new SwitchInflate(limited, output);
					inflate.run();
				default:
					throw 'Unsupported ZIP compression method $method for "${entry.name}"';
			}
		}
		catch (e:Dynamic)
		{
			output.close();
			throw e;
		}

		output.close();

		if (output.count != Std.int(entry.uncompressedSize))
		{
			throw 'Size mismatch for "${entry.name}": expected ${Std.int(entry.uncompressedSize)} bytes, got ${output.count}';
		}

		if (output.getCrc() != entry.crc)
		{
			throw 'CRC mismatch for "${entry.name}"';
		}
	}

	private static function copyStored(file:FileInput, output:SwitchCountingOutput, length:Float):Void
	{
		var remaining = Std.int(length);
		final buffer = Bytes.alloc(COPY_BUFFER_SIZE);

		while (remaining > 0)
		{
			final chunk = Std.int(Math.min(remaining, buffer.length));
			final read = file.readBytes(buffer, 0, chunk);

			if (read <= 0)
				throw "Unexpected end of ZIP data";

			output.writeBytes(buffer, 0, read);
			remaining -= read;
		}
	}

	private static function readCentralDirectory(file:FileInput, zipPath:String):Array<SwitchZipEntry>
	{
		final size = FileSystem.stat(zipPath).size;
		final tailLength = Std.int(Math.min(size, 22 + 0xFFFF));

		file.seek(size - tailLength, SeekBegin);

		final tail = file.read(tailLength);
		var eocd = -1;

		var index = tailLength - 22;

		while (index >= 0)
		{
			if (u32(tail, index) == EOCD_SIGNATURE)
			{
				eocd = index;
				break;
			}

			index--;
		}

		if (eocd < 0)
			throw "End of central directory not found; the file is not a valid ZIP";

		var totalEntries:Float = u16(tail, eocd + 10);
		var centralSize = u32f(tail, eocd + 12);
		var centralOffset = u32f(tail, eocd + 16);

		if (totalEntries == 0xFFFF || centralSize == 0xFFFFFFFF || centralOffset == 0xFFFFFFFF)
		{
			var locator = eocd - 20;

			if (locator < 0 || u32(tail, locator) != ZIP64_LOCATOR_SIGNATURE)
				throw "ZIP64 locator not found";

			final zip64Offset = u64(tail, locator + 8);

			file.seek(Std.int(zip64Offset), SeekBegin);

			if (readU32(file) != ZIP64_EOCD_SIGNATURE)
				throw "Invalid ZIP64 end of central directory";

			readU64(file); // size of the record
			readU16(file); // version made by
			readU16(file); // version needed
			readU32(file); // disk number
			readU32(file); // central directory disk
			readU64(file); // entries on this disk
			totalEntries = readU64(file);
			centralSize = readU64(file);
			centralOffset = readU64(file);
		}

		file.seek(Std.int(centralOffset), SeekBegin);

		final entries = new Array<SwitchZipEntry>();

		for (_ in 0...Std.int(totalEntries))
		{
			if (readU32(file) != CENTRAL_SIGNATURE)
				throw "Invalid central directory entry";

			readU16(file); // version made by
			readU16(file); // version needed
			final flags = readU16(file);
			final method = readU16(file);
			readU16(file); // modification time
			readU16(file); // modification date
			final crc = readU32(file);
			var compressedSize = u32fInput(file);
			var uncompressedSize = u32fInput(file);
			final nameLength = readU16(file);
			final extraLength = readU16(file);
			final commentLength = readU16(file);
			final diskStart = readU16(file);
			readU16(file); // internal attributes
			readU32(file); // external attributes
			var localOffset = u32fInput(file);

			final name = file.read(nameLength).toString();
			final extra = file.read(extraLength);

			if (commentLength > 0)
				file.read(commentLength);

			if (compressedSize == 0xFFFFFFFF
				|| uncompressedSize == 0xFFFFFFFF
				|| localOffset == 0xFFFFFFFF
				|| diskStart == 0xFFFF)
			{
				final zip64 = parseZip64Extra(extra, uncompressedSize, compressedSize, localOffset, diskStart);

				uncompressedSize = zip64.uncompressedSize;
				compressedSize = zip64.compressedSize;
				localOffset = zip64.localOffset;
			}

			entries.push({
				name: name,
				method: method,
				flags: flags,
				crc: crc,
				compressedSize: compressedSize,
				uncompressedSize: uncompressedSize,
				localOffset: localOffset,
				isDirectory: name.length > 0 && StringTools.endsWith(name, "/")
			});
		}

		return entries;
	}

	private static function parseZip64Extra(extra:Bytes, uncompressedSize:Float, compressedSize:Float, localOffset:Float,
			diskStart:Int):{uncompressedSize:Float, compressedSize:Float, localOffset:Float}
	{
		var position = 0;

		while (position + 4 <= extra.length)
		{
			final id = u16(extra, position);
			final size = u16(extra, position + 2);
			position += 4;

			if (id == 0x0001)
			{
				var cursor = position;

				if (uncompressedSize == 0xFFFFFFFF)
				{
					uncompressedSize = u64(extra, cursor);
					cursor += 8;
				}

				if (compressedSize == 0xFFFFFFFF)
				{
					compressedSize = u64(extra, cursor);
					cursor += 8;
				}

				if (localOffset == 0xFFFFFFFF)
				{
					localOffset = u64(extra, cursor);
					cursor += 8;
				}

				if (diskStart == 0xFFFF)
					cursor += 4;

				break;
			}

			position += size;
		}

		return {
			uncompressedSize: uncompressedSize,
			compressedSize: compressedSize,
			localOffset: localOffset
		};
	}

	private static function detectRootPrefix(entries:Array<SwitchZipEntry>):String
	{
		final firstSegments = new Map<String, Bool>();
		var hasNested = false;

		for (entry in entries)
		{
			final name = normalizeName(entry.name);

			if (name.length == 0)
				continue;

			final slash = name.indexOf("/");

			if (slash >= 0)
			{
				firstSegments.set(name.substr(0, slash), true);
				hasNested = true;
			}
			else
			{
				firstSegments.set(name, true);
			}
		}

		if (!hasNested || firstSegments.keys().hasNext() == false)
			return "";

		final keys = [for (key in firstSegments.keys()) key];

		if (keys.length != 1)
			return "";

		final prefix = keys[0] + "/";

		for (entry in entries)
		{
			var name = normalizeName(entry.name);

			if (name.length == 0)
				continue;

			if (name == keys[0] || StringTools.startsWith(name, prefix))
				continue;

			return "";
		}

		return prefix;
	}

	private static function normalizeName(name:String):String
	{
		var result = name.split("\\").join("/");

		while (StringTools.startsWith(result, "/"))
			result = result.substr(1);

		if (result.length >= 2 && result.charAt(1) == ":")
			result = result.substr(2);

		return result;
	}

	private static function sanitize(name:String):String
	{
		final segments = name.split("/");
		final result = new Array<String>();

		for (segment in segments)
		{
			if (segment == "" || segment == ".")
				continue;

			if (segment == "..")
				throw 'Unsafe ZIP entry "$name"';

			if (segment.indexOf(":") >= 0 || segment.indexOf("\x00") >= 0)
				throw 'Unsafe ZIP entry "$name"';

			result.push(segment);
		}

		return result.join("/");
	}

	public static function ensureDirectory(path:String):Void
	{
		if (path == null || path == "" || path == "." || path == "/")
			return;

		if (FileSystem.exists(path))
			return;

		final parent = Path.directory(path);

		if (parent != null && parent != "" && parent != path)
			ensureDirectory(parent);

		FileSystem.createDirectory(path);
	}

	/**
		Copies every file under `source` into `destination`, overwriting files
		that already exist and creating folders as needed. Files already in
		`destination` that are not part of `source` (user mods, extra maps)
		are left untouched, so an asset update never wipes them.
	**/
	public static function mergeInto(source:String, destination:String):Void
	{
		ensureDirectory(destination);

		for (entry in FileSystem.readDirectory(source))
		{
			final from = source + "/" + entry;
			final to = destination + "/" + entry;

			if (FileSystem.isDirectory(from))
			{
				mergeInto(from, to);
				continue;
			}

			if (FileSystem.exists(to))
			{
				if (FileSystem.isDirectory(to))
					deleteDirectory(to);
				else
					FileSystem.deleteFile(to);
			}

			try
			{
				FileSystem.rename(from, to);
			}
			catch (e:Dynamic)
			{
				// Rename can fail on some circumstances; fall back to a
				// copy so the update is not blocked.
				File.copy(from, to);

				try
				{
					FileSystem.deleteFile(from);
				}
				catch (e2:Dynamic) {}
			}
		}
	}

	public static function deleteDirectory(path:String):Void
	{
		if (!FileSystem.exists(path))
			return;

		if (!FileSystem.isDirectory(path))
		{
			FileSystem.deleteFile(path);
			return;
		}

		for (entry in FileSystem.readDirectory(path))
		{
			deleteDirectory(path + "/" + entry);
		}

		FileSystem.deleteDirectory(path);
	}

	private static inline function u16(bytes:Bytes, position:Int):Int
	{
		return bytes.get(position) | (bytes.get(position + 1) << 8);
	}

	private static inline function u32(bytes:Bytes, position:Int):Int
	{
		return bytes.get(position)
			| (bytes.get(position + 1) << 8)
			| (bytes.get(position + 2) << 16)
			| (bytes.get(position + 3) << 24);
	}

	private static inline function u32f(bytes:Bytes, position:Int):Float
	{
		return bytes.get(position)
			+ bytes.get(position + 1) * 256.0
			+ bytes.get(position + 2) * 65536.0
			+ bytes.get(position + 3) * 16777216.0;
	}

	private static inline function u64(bytes:Bytes, position:Int):Float
	{
		return u32f(bytes, position) + u32f(bytes, position + 4) * 4294967296.0;
	}

	private static function readU16(file:FileInput):Int
	{
		final low = file.readByte();
		final high = file.readByte();
		return low | (high << 8);
	}

	private static function readU32(file:FileInput):Int
	{
		final b0 = file.readByte();
		final b1 = file.readByte();
		final b2 = file.readByte();
		final b3 = file.readByte();
		return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
	}

	private static function u32fInput(file:FileInput):Float
	{
		final b0 = file.readByte();
		final b1 = file.readByte();
		final b2 = file.readByte();
		final b3 = file.readByte();
		return b0 + b1 * 256.0 + b2 * 65536.0 + b3 * 16777216.0;
	}

	private static function readU64(file:FileInput):Float
	{
		var low = u32fInput(file);
		var high = u32fInput(file);
		return low + high * 4294967296.0;
	}
}

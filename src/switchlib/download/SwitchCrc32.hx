package switchlib.download;

/**
	Streaming CRC-32 (IEEE 802.3), used to validate ZIP entries while they are
	being extracted. Kept local so the extractor does not need the whole file
	in memory.
**/
@:keep
@:noCompletion
final class SwitchCrc32
{
	private static var table:Array<Int> = null;

	private var current:Int = 0xFFFFFFFF;

	public function new() {}

	public function reset():Void
	{
		current = 0xFFFFFFFF;
	}

	public function updateByte(value:Int):Void
	{
		current = getTable()[(current ^ value) & 0xFF] ^ (current >>> 8);
	}

	public function updateBytes(bytes:haxe.io.Bytes, position:Int, length:Int):Void
	{
		final lookup = getTable();

		for (i in 0...length)
		{
			current = lookup[(current ^ bytes.get(position + i)) & 0xFF] ^ (current >>> 8);
		}
	}

	public function get():Int
	{
		return current ^ 0xFFFFFFFF;
	}

	private static function getTable():Array<Int>
	{
		if (table != null)
			return table;

		table = new Array<Int>();

		for (i in 0...256)
		{
			var value = i;

			for (_ in 0...8)
			{
				value = ((value & 1) != 0) ? (0xEDB88320 ^ (value >>> 1)) : (value >>> 1);
			}

			table.push(value);
		}

		return table;
	}
}

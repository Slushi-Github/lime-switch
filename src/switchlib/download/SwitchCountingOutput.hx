package switchlib.download;

import haxe.io.Bytes;
import haxe.io.Output;

/**
	Forwards writes to another output while counting bytes and updating a
	CRC-32. Used by the ZIP extractor to validate each entry on the fly.
**/
@:noCompletion
final class SwitchCountingOutput extends Output
{
	private var target:Output;
	private var crc:SwitchCrc32;

	public var count(default, null):Int = 0;

	public function new(target:Output)
	{
		this.target = target;
		this.crc = new SwitchCrc32();
	}

	override public function writeByte(value:Int):Void
	{
		target.writeByte(value);
		crc.updateByte(value);
		count++;
	}

	override public function writeBytes(buffer:Bytes, position:Int, length:Int):Int
	{
		final written = target.writeBytes(buffer, position, length);
		crc.updateBytes(buffer, position, written);
		count += written;
		return written;
	}

	override public function flush():Void
	{
		target.flush();
	}

	override public function close():Void
	{
		target.close();
	}

	public function getCrc():Int
	{
		return crc.get();
	}
}

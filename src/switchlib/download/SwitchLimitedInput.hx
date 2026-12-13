package switchlib.download;

import haxe.io.Eof;
import haxe.io.Input;

/**
	Wraps an input and stops after `length` bytes, so the DEFLATE decoder can
	read from the ZIP file without ever crossing into the next local header.
**/
@:noCompletion
final class SwitchLimitedInput extends Input
{
	private var source:Input;
	private var remaining:Int;

	public function new(source:Input, length:Int)
	{
		this.source = source;
		this.remaining = length;
	}

	public function getRemaining():Int
	{
		return remaining;
	}

	override public function readByte():Int
	{
		if (remaining <= 0)
			throw new Eof();

		remaining--;
		return source.readByte();
	}

	override public function readBytes(buffer:haxe.io.Bytes, position:Int, length:Int):Int
	{
		if (remaining <= 0)
			return 0;

		final requested = Std.int(Math.min(length, remaining));
		final read = source.readBytes(buffer, position, requested);
		remaining -= read;
		return read;
	}
}

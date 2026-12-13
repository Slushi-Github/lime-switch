package switchlib.download;

import haxe.io.Bytes;
import haxe.io.BytesBuffer;
import haxe.io.Eof;
import haxe.io.Input;

/**
	Small buffered reader used to parse HTTP headers without losing the bytes
	that follow them. `haxe.io.Input` has no push-back, and the response body
	usually arrives in the same TCP segment as the headers.
**/
@:noCompletion
final class SwitchBufferedInput
{
	private var source:Input;
	private var buffer:Bytes;
	private var position:Int = 0;
	private var length:Int = 0;
	private var ended:Bool = false;

	public function new(source:Input, size:Int = 8192)
	{
		this.source = source;
		this.buffer = Bytes.alloc(size);
	}

	/**
		Reads one CRLF-terminated line (the CR is stripped). Returns an empty
		string for a blank line.
	**/
	public function readLine():String
	{
		final bytes = new BytesBuffer();

		while (true)
		{
			if (position >= length && !fill())
				break;

			final value = buffer.get(position++);

			if (value == 10)
				break;

			bytes.addByte(value);
		}

		var result = bytes.getBytes().toString();

		if (StringTools.endsWith(result, "\r"))
			result = result.substr(0, result.length - 1);

		return result;
	}

	/**
		Reads up to `count` bytes into `destination`. Returns 0 at end of
		stream.
	**/
	public function readSome(destination:Bytes, destinationPosition:Int, count:Int):Int
	{
		if (position >= length && !fill())
			return 0;

		final available = Std.int(Math.min(count, length - position));
		destination.blit(destinationPosition, buffer, position, available);
		position += available;
		return available;
	}

	private function fill():Bool
	{
		if (ended)
			return false;

		try
		{
			length = source.readBytes(buffer, 0, buffer.length);
			position = 0;
		}
		catch (e:Eof)
		{
			length = 0;
			position = 0;
		}

		if (length <= 0)
		{
			ended = true;
			length = 0;
			position = 0;
			return false;
		}

		return true;
	}
}

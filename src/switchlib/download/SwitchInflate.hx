package switchlib.download;

import haxe.io.Bytes;
import haxe.io.Input;
import haxe.io.Output;

/**
	Streaming DEFLATE (RFC 1951) decoder written in pure Haxe.

	A ZIP decompressor for the Switch.
**/
class SwitchInflate
{
	private static inline final WINDOW_SIZE = 0x8000;
	private static inline final WINDOW_MASK = 0x7FFF;
	private static inline final OUTPUT_BUFFER_SIZE = 0x10000;
	private static inline final INPUT_BUFFER_SIZE = 0x4000;
	private static inline final MAX_BITS = 15;

	private static final LENGTH_BASE = [
		3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
	];
	private static final LENGTH_EXTRA = [
		0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
	];
	private static final DISTANCE_BASE = [
		1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
		8193, 12289, 16385, 24577
	];
	private static final DISTANCE_EXTRA = [
		0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
	];
	private static final CODE_LENGTH_ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

	private static var fixedLiteralTable:HuffmanTable = null;
	private static var fixedDistanceTable:HuffmanTable = null;

	private var src:Input;
	private var dst:Output;

	private var inputBuffer:Bytes;
	private var inputLength:Int = 0;
	private var inputPosition:Int = 0;
	private var inputEnded:Bool = false;

	private var bitBuffer:Int = 0;
	private var bitCount:Int = 0;

	private var window:Bytes;
	private var windowPosition:Int = 0;
	private var totalOutput:Int = 0;

	private var outputBuffer:Bytes;
	private var outputLength:Int = 0;

	public function new(src:Input, dst:Output)
	{
		this.src = src;
		this.dst = dst;

		inputBuffer = Bytes.alloc(INPUT_BUFFER_SIZE);
		window = Bytes.alloc(WINDOW_SIZE);
		outputBuffer = Bytes.alloc(OUTPUT_BUFFER_SIZE);
	}

	/**
		Decompresses the stream until the final block is consumed.
		@return the number of bytes written to `dst`.
	**/
	public function run():Int
	{
		var isFinal = false;

		while (!isFinal)
		{
			isFinal = getBits(1) == 1;
			final type = getBits(2);

			switch (type)
			{
				case 0:
					storedBlock();
				case 1:
					huffmanBlock(getFixedLiteralTable(), getFixedDistanceTable());
				case 2:
					dynamicBlock();
				default:
					throw "Invalid DEFLATE block type " + type;
			}
		}

		flush();
		return totalOutput;
	}

	private function storedBlock():Void
	{
		alignToByte();

		var length = readAlignedByte();
		length |= readAlignedByte() << 8;
		var inverse = readAlignedByte();
		inverse |= readAlignedByte() << 8;

		if ((length ^ 0xFFFF) != inverse)
			throw "Invalid DEFLATE stored block length";

		for (_ in 0...length)
		{
			putByte(readAlignedByte());
		}
	}

	private function dynamicBlock():Void
	{
		final literalCount = getBits(5) + 257;
		final distanceCount = getBits(5) + 1;
		final codeLengthCount = getBits(4) + 4;

		final codeLengths = [for (_ in 0...19) 0];

		for (i in 0...codeLengthCount)
		{
			codeLengths[CODE_LENGTH_ORDER[i]] = getBits(3);
		}

		final codeLengthTable = buildTable(codeLengths, 7);
		final lengths = new Array<Int>();
		final total = literalCount + distanceCount;

		while (lengths.length < total)
		{
			final symbol = decode(codeLengthTable);

			if (symbol < 16)
			{
				lengths.push(symbol);
			}
			else if (symbol == 16)
			{
				if (lengths.length == 0)
					throw "Invalid DEFLATE repeat without previous length";

				var previous = lengths[lengths.length - 1];
				var repeat = 3 + getBits(2);

				for (_ in 0...repeat)
					lengths.push(previous);
			}
			else if (symbol == 17)
			{
				var repeat = 3 + getBits(3);

				for (_ in 0...repeat)
					lengths.push(0);
			}
			else if (symbol == 18)
			{
				var repeat = 11 + getBits(7);

				for (_ in 0...repeat)
					lengths.push(0);
			}
			else
			{
				throw "Invalid DEFLATE code length symbol " + symbol;
			}
		}

		if (lengths.length != total)
			throw "Invalid DEFLATE code length table";

		final literalLengths = lengths.slice(0, literalCount);
		final distanceLengths = lengths.slice(literalCount, total);

		huffmanBlock(buildTable(literalLengths, maxBits(literalLengths)), buildTable(distanceLengths, maxBits(distanceLengths)));
	}

	private function huffmanBlock(literalTable:HuffmanTable, distanceTable:HuffmanTable):Void
	{
		while (true)
		{
			final symbol = decode(literalTable);

			if (symbol < 256)
			{
				putByte(symbol);
			}
			else if (symbol == 256)
			{
				return;
			}
			else
			{
				final lengthIndex = symbol - 257;

				if (lengthIndex >= LENGTH_BASE.length)
					throw "Invalid DEFLATE length symbol " + symbol;

				final length = LENGTH_BASE[lengthIndex] + getBits(LENGTH_EXTRA[lengthIndex]);
				final distanceSymbol = decode(distanceTable);

				if (distanceSymbol >= DISTANCE_BASE.length)
					throw "Invalid DEFLATE distance symbol " + distanceSymbol;

				final distance = DISTANCE_BASE[distanceSymbol] + getBits(DISTANCE_EXTRA[distanceSymbol]);

				if (distance > totalOutput)
					throw "Invalid DEFLATE back-reference";

				for (_ in 0...length)
				{
					putByte(window.get((windowPosition - distance) & WINDOW_MASK));
				}
			}
		}
	}

	private inline function putByte(value:Int):Void
	{
		outputBuffer.set(outputLength++, value);
		window.set(windowPosition, value);
		windowPosition = (windowPosition + 1) & WINDOW_MASK;
		totalOutput++;

		if (outputLength == outputBuffer.length)
			flush();
	}

	private function flush():Void
	{
		if (outputLength > 0)
		{
			dst.writeBytes(outputBuffer, 0, outputLength);
			outputLength = 0;
		}
	}

	private inline function alignToByte():Void
	{
		final drop = bitCount & 7;

		if (drop > 0)
		{
			bitBuffer >>>= drop;
			bitCount -= drop;
		}
	}

	private function readAlignedByte():Int
	{
		if (bitCount >= 8)
		{
			final value = bitBuffer & 0xFF;
			bitBuffer >>>= 8;
			bitCount -= 8;
			return value;
		}

		return readRawByte();
	}

	private inline function getBits(count:Int):Int
	{
		fillBits(count);

		if (bitCount < count)
			throw "Unexpected end of DEFLATE stream";

		final value = bitBuffer & ((1 << count) - 1);
		bitBuffer >>>= count;
		bitCount -= count;
		return value;
	}

	private inline function peekBits(count:Int):Int
	{
		fillBits(count);
		return bitBuffer & ((1 << count) - 1);
	}

	private function fillBits(count:Int):Void
	{
		while (bitCount < count)
		{
			var value:Int;

			if (inputPosition < inputLength)
			{
				value = inputBuffer.get(inputPosition++);
			}
			else
			{
				if (!refill())
					return;

				value = inputBuffer.get(inputPosition++);
			}

			bitBuffer |= value << bitCount;
			bitCount += 8;
		}
	}

	private function readRawByte():Int
	{
		if (inputPosition >= inputLength && !refill())
			throw "Unexpected end of DEFLATE stream";

		return inputBuffer.get(inputPosition++);
	}

	private function refill():Bool
	{
		if (inputEnded)
			return false;

		try
		{
			inputLength = src.readBytes(inputBuffer, 0, inputBuffer.length);
			inputPosition = 0;
		}
		catch (e:haxe.io.Eof)
		{
			inputLength = 0;
			inputPosition = 0;
		}

		if (inputLength <= 0)
		{
			inputLength = 0;
			inputPosition = 0;
			inputEnded = true;
			return false;
		}

		return true;
	}

	private function decode(table:HuffmanTable):Int
	{
		final index = peekBits(table.bits);
		final entry = table.entries[index];
		final length = entry >>> 16;

		if (length == 0 || length > bitCount)
			throw "Invalid DEFLATE Huffman code";

		bitBuffer >>>= length;
		bitCount -= length;
		return entry & 0xFFFF;
	}

	private static function maxBits(lengths:Array<Int>):Int
	{
		var result = 0;

		for (length in lengths)
		{
			if (length > result)
				result = length;
		}

		return result == 0 ? 1 : result;
	}

	private static function buildTable(lengths:Array<Int>, bits:Int):HuffmanTable
	{
		if (bits < 1)
			bits = 1;

		if (bits > MAX_BITS)
			throw "Invalid DEFLATE Huffman table size " + bits;

		final counts = [for (_ in 0...(bits + 1)) 0];

		for (length in lengths)
		{
			if (length > bits)
				throw "Invalid DEFLATE Huffman code length " + length;

			if (length > 0)
				counts[length]++;
		}

		final nextCode = [for (_ in 0...(bits + 1)) 0];
		var code = 0;

		for (length in 1...(bits + 1))
		{
			code = (code + counts[length - 1]) << 1;
			nextCode[length] = code;
		}

		final size = 1 << bits;
		final entries = [for (_ in 0...size) 0];

		for (symbol in 0...lengths.length)
		{
			final length = lengths[symbol];

			if (length == 0)
				continue;

			final current = nextCode[length]++;
			var reversed = 0;
			var value = current;

			for (_ in 0...length)
			{
				reversed = (reversed << 1) | (value & 1);
				value >>= 1;
			}

			var step = 1 << length;
			var index = reversed;
			var entry = (length << 16) | symbol;

			while (index < size)
			{
				entries[index] = entry;
				index += step;
			}
		}

		return {bits: bits, entries: entries};
	}

	private static function getFixedLiteralTable():HuffmanTable
	{
		if (fixedLiteralTable == null)
		{
			final lengths = [for (_ in 0...288) 0];

			for (i in 0...144)
				lengths[i] = 8;
			for (i in 144...256)
				lengths[i] = 9;
			for (i in 256...280)
				lengths[i] = 7;
			for (i in 280...288)
				lengths[i] = 8;

			fixedLiteralTable = buildTable(lengths, 9);
		}

		return fixedLiteralTable;
	}

	private static function getFixedDistanceTable():HuffmanTable
	{
		if (fixedDistanceTable == null)
		{
			final lengths = [for (_ in 0...32) 5];
			fixedDistanceTable = buildTable(lengths, 5);
		}

		return fixedDistanceTable;
	}
}

@:noCompletion
private typedef HuffmanTable = {
	var bits:Int;
	var entries:Array<Int>;
}

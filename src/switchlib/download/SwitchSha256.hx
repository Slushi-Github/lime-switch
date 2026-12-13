package switchlib.download;

import haxe.io.Bytes;

/**
	Streaming SHA-256, used only when `LIME_SWITCH_DOWNLOAD_ASSETS_SHA256` is
	set. The standard `haxe.crypto.Sha256` needs the whole file in memory, and
	the assets archive is hundreds of megabytes, so the hash is computed while
	the file is read back in chunks.
**/
@:keep
@:noCompletion
final class SwitchSha256
{
	private static final K = [
		0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5, 0xD807AA98, 0x12835B01,
		0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC,
		0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA, 0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147,
		0x06CA6351, 0x14292967, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
		0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070, 0x19A4C116, 0x1E376C08,
		0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
		0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2
	];

	private var h0:Int;
	private var h1:Int;
	private var h2:Int;
	private var h3:Int;
	private var h4:Int;
	private var h5:Int;
	private var h6:Int;
	private var h7:Int;

	private var buffer:Bytes;
	private var bufferLength:Int;
	private var totalBytes:Float;

	public function new()
	{
		buffer = Bytes.alloc(64);
		reset();
	}

	public function reset():Void
	{
		h0 = 0x6A09E667;
		h1 = 0xBB67AE85;
		h2 = 0x3C6EF372;
		h3 = 0xA54FF53A;
		h4 = 0x510E527F;
		h5 = 0x9B05688C;
		h6 = 0x1F83D9AB;
		h7 = 0x5BE0CD19;

		bufferLength = 0;
		totalBytes = 0;
	}

	public function update(bytes:Bytes, position:Int, length:Int):Void
	{
		totalBytes += length;

		var offset = 0;

		while (offset < length)
		{
			var available = 64 - bufferLength;
			var chunk = Std.int(Math.min(available, length - offset));

			buffer.blit(bufferLength, bytes, position + offset, chunk);
			bufferLength += chunk;
			offset += chunk;

			if (bufferLength == 64)
			{
				processBlock(buffer, 0);
				bufferLength = 0;
			}
		}
	}

	public function digest():Bytes
	{
		final bitLength = totalBytes * 8;

		buffer.set(bufferLength++, 0x80);

		if (bufferLength > 56)
		{
			while (bufferLength < 64)
				buffer.set(bufferLength++, 0);

			processBlock(buffer, 0);
			bufferLength = 0;
		}

		while (bufferLength < 56)
			buffer.set(bufferLength++, 0);

		for (i in 0...8)
		{
			buffer.set(56 + i, Std.int((bitLength / Math.pow(256, 7 - i))) & 0xFF);
		}

		processBlock(buffer, 0);

		var result = Bytes.alloc(32);
		writeInt(result, 0, h0);
		writeInt(result, 4, h1);
		writeInt(result, 8, h2);
		writeInt(result, 12, h3);
		writeInt(result, 16, h4);
		writeInt(result, 20, h5);
		writeInt(result, 24, h6);
		writeInt(result, 28, h7);
		return result;
	}

	public static function hex(bytes:Bytes):String
	{
		final result = new StringBuf();

		for (i in 0...bytes.length)
		{
			final value = bytes.get(i);

			if (value < 16)
				result.add("0");

			result.add(StringTools.hex(value));
		}

		return result.toString();
	}

	private function processBlock(bytes:Bytes, position:Int):Void
	{
		final w = [for (_ in 0...64) 0];

		for (i in 0...16)
		{
			w[i] = (bytes.get(position + i * 4) << 24)
				| (bytes.get(position + i * 4 + 1) << 16)
				| (bytes.get(position + i * 4 + 2) << 8)
				| bytes.get(position + i * 4 + 3);
		}

		for (i in 16...64)
		{
			var s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
			var s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}

		var a = h0;
		var b = h1;
		var c = h2;
		var d = h3;
		var e = h4;
		var f = h5;
		var g = h6;
		var h = h7;

		for (i in 0...64)
		{
			final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
			final ch = (e & f) ^ (~e & g);
			final temp1 = h + s1 + ch + K[i] + w[i];
			final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
			final maj = (a & b) ^ (a & c) ^ (b & c);
			final temp2 = s0 + maj;

			h = g;
			g = f;
			f = e;
			e = d + temp1;
			d = c;
			c = b;
			b = a;
			a = temp1 + temp2;
		}

		h0 += a;
		h1 += b;
		h2 += c;
		h3 += d;
		h4 += e;
		h5 += f;
		h6 += g;
		h7 += h;
	}

	private static inline function rotr(value:Int, count:Int):Int
	{
		return (value >>> count) | (value << (32 - count));
	}

	private static function writeInt(bytes:Bytes, position:Int, value:Int):Void
	{
		bytes.set(position, (value >>> 24) & 0xFF);
		bytes.set(position + 1, (value >>> 16) & 0xFF);
		bytes.set(position + 2, (value >>> 8) & 0xFF);
		bytes.set(position + 3, value & 0xFF);
	}
}

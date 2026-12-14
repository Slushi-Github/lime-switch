package switchlib.download;

import haxe.io.Bytes;
import sys.io.File;

@:noCompletion
typedef SwitchHttpProgress = (downloaded:Float, total:Float) -> Void;

@:noCompletion
private typedef SwitchUrlParts = {
	var secure:Bool;
	var host:String;
	var port:Int;
	var path:String;
}

/**
	Minimal HTTP client used to fetch the assets archive.

	`sys.Http` returns the body as a `String`, which can corrupt a binary ZIP,
	so this reads the socket directly..

	Redirects are followed (up to five), `Content-Length` and chunked bodies
	are supported, and the body is written straight to disk so the archive is
	never held in memory.
**/
@:keep
@:noCompletion
final class SwitchHttpDownload
{
	private static inline final CONNECT_TIMEOUT = 30.0;
	private static inline final READ_TIMEOUT = 120.0;
	private static inline final MAX_REDIRECTS = 5;
	private static inline final BUFFER_SIZE = 0x10000;

	/**
		Downloads `url` into `destination`.
		@param onProgress called with (downloaded, total); total is 0 when the server does not send `Content-Length`.
		@param expectedSha256 optional lowercase hex digest to verify after the download.
		@param timeout optional socket timeout in seconds (0 keeps the defaults). Used for the tiny signature file, which must not delay the boot.
	**/
	public static function download(url:String, destination:String, onProgress:SwitchHttpProgress = null, expectedSha256:String = null,
			timeout:Float = 0):Void
	{
		var current = url;
		var redirects = 0;

		while (true)
		{
			var parts = parseUrl(current);
			var socket = openSocket(parts, timeout);

			try
			{
				var reader = new SwitchBufferedInput(socket.input);

				sendRequest(socket, parts);

				var status = readStatus(reader);
				var headers = readHeaders(reader);

				if (status >= 300 && status < 400)
				{
					final location = headers.get("location");

					if (location == null || location == "")
						throw 'HTTP $status without a Location header';

					current = resolveUrl(parts, location);
					redirects++;

					if (redirects > MAX_REDIRECTS)
						throw "Too many HTTP redirects";

					closeSocket(socket);
					continue;
				}

				if (status != 200)
					throw 'HTTP $status while downloading "$current"';

				writeBody(reader, headers, destination, onProgress);
				closeSocket(socket);
				break;
			}
			catch (e:Dynamic)
			{
				closeSocket(socket);
				throw e;
			}
		}

		if (expectedSha256 != null && expectedSha256 != "")
			verifySha256(destination, expectedSha256);
	}

	private static function openSocket(parts:SwitchUrlParts, timeout:Float):sys.net.Socket
	{
		final host = new sys.net.Host(parts.host);
		var socket:sys.net.Socket;
		final connectTimeout = (timeout > 0) ? timeout : CONNECT_TIMEOUT;
		final readTimeout = (timeout > 0) ? timeout : READ_TIMEOUT;

		if (parts.secure)
		{
			var secureSocket = new sys.ssl.Socket();
			// SNI has to be set before connecting.
			secureSocket.setHostname(parts.host);
			socket = secureSocket;
		}
		else
		{
			socket = new sys.net.Socket();
		}

		socket.setTimeout(connectTimeout);

		try
		{
			socket.connect(host, parts.port);
		}
		catch (e:Dynamic)
		{
			// connect() also runs the TLS handshake on a secure socket, and a
			// failed handshake would otherwise leak the socket and its TLS
			// context. The signature check retries with a new socket.
			closeSocket(socket);
			throw e;
		}

		socket.setTimeout(readTimeout);
		return socket;
	}

	private static function closeSocket(socket:sys.net.Socket):Void
	{
		try
		{
			socket.close();
		}
		catch (e:Dynamic) {}
	}

	private static function sendRequest(socket:sys.net.Socket, parts:SwitchUrlParts):Void
	{
		final defaultPort = parts.secure ? 443 : 80;
		var hostHeader = parts.host;

		if (parts.port != defaultPort)
			hostHeader += ":" + parts.port;

		final request = "GET " + parts.path + " HTTP/1.1\r\n"
			+ "Host: " + hostHeader + "\r\n"
			+ "User-Agent: Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36\r\n"
			+ "Accept: */*\r\n"
			+ "Accept-Encoding: identity\r\n"
			+ "Connection: close\r\n"
			+ "\r\n";

		socket.output.writeString(request);
		socket.output.flush();
	}

	private static function readStatus(reader:SwitchBufferedInput):Int
	{
		var line = reader.readLine();

		while (line == "")
			line = reader.readLine();

		if (!StringTools.startsWith(line, "HTTP/"))
			throw 'Invalid HTTP response: "$line"';

		final space = line.indexOf(" ");

		if (space < 0)
			throw 'Invalid HTTP status line: "$line"';

		final code = Std.parseInt(line.substr(space + 1, 3));

		if (code == null)
			throw 'Invalid HTTP status code: "$line"';

		return code;
	}

	private static function readHeaders(reader:SwitchBufferedInput):Map<String, String>
	{
		final headers = new Map<String, String>();

		while (true)
		{
			final line = reader.readLine();

			if (line == "")
				break;

			final colon = line.indexOf(":");

			if (colon < 0)
				continue;

			final name = StringTools.trim(line.substr(0, colon)).toLowerCase();
			final value = StringTools.trim(line.substr(colon + 1));

			if (headers.exists(name))
				headers.set(name, headers.get(name) + ", " + value);
			else
				headers.set(name, value);
		}

		return headers;
	}

	private static function writeBody(reader:SwitchBufferedInput, headers:Map<String, String>, destination:String,
			onProgress:SwitchHttpProgress):Void
	{
		final output = File.write(destination, true);

		try
		{
			var total:Float = 0;
			final contentLength = headers.get("content-length");

			if (contentLength != null)
				total = Std.parseFloat(contentLength);

			final transferEncoding = headers.get("transfer-encoding");

			if (transferEncoding != null && transferEncoding.toLowerCase().indexOf("chunked") >= 0)
			{
				writeChunkedBody(reader, output, onProgress);
			}
			else if (total > 0)
			{
				copyBody(reader, output, Std.int(total), onProgress, total);
			}
			else
			{
				copyUntilEnd(reader, output, onProgress);
			}
		}
		catch (e:Dynamic)
		{
			output.close();
			throw e;
		}

		output.close();
	}

	private static function writeChunkedBody(reader:SwitchBufferedInput, output:sys.io.FileOutput,
			onProgress:SwitchHttpProgress):Void
	{
		var downloaded:Float = 0;
		final buffer = Bytes.alloc(BUFFER_SIZE);

		while (true)
		{
			var line = reader.readLine();

			while (line == "")
				line = reader.readLine();

			final semicolon = line.indexOf(";");
			final sizeText = StringTools.trim(semicolon >= 0 ? line.substr(0, semicolon) : line);
			final chunkSize = Std.parseInt("0x" + sizeText);

			if (chunkSize == null || chunkSize < 0)
				throw 'Invalid chunk size "$sizeText"';

			if (chunkSize == 0)
			{
				// Consume optional trailers.
				while (true)
				{
					final trailer = reader.readLine();

					if (trailer == "")
						break;
				}

				break;
			}

			var remaining = chunkSize;

			while (remaining > 0)
			{
				var read = reader.readSome(buffer, 0, Std.int(Math.min(remaining, buffer.length)));

				if (read <= 0)
					throw "Unexpected end of chunked HTTP body";

				output.writeBytes(buffer, 0, read);
				remaining -= read;
				downloaded += read;

				if (onProgress != null)
					onProgress(downloaded, 0);
			}

			// Trailing CRLF after the chunk data.
			reader.readLine();
		}
	}

	private static function copyBody(reader:SwitchBufferedInput, output:sys.io.FileOutput, length:Int,
			onProgress:SwitchHttpProgress, total:Float):Void
	{
		final buffer = Bytes.alloc(BUFFER_SIZE);
		var remaining = length;
		var downloaded:Float = 0;

		while (remaining > 0)
		{
			final read = reader.readSome(buffer, 0, Std.int(Math.min(remaining, buffer.length)));

			if (read <= 0)
				throw "Unexpected end of HTTP body";

			output.writeBytes(buffer, 0, read);
			remaining -= read;
			downloaded += read;

			if (onProgress != null)
				onProgress(downloaded, total);
		}
	}

	private static function copyUntilEnd(reader:SwitchBufferedInput, output:sys.io.FileOutput,
			onProgress:SwitchHttpProgress):Void
	{
		final buffer = Bytes.alloc(BUFFER_SIZE);
		var downloaded:Float = 0;

		while (true)
		{
			final read = reader.readSome(buffer, 0, buffer.length);

			if (read <= 0)
				break;

			output.writeBytes(buffer, 0, read);
			downloaded += read;

			if (onProgress != null)
				onProgress(downloaded, 0);
		}
	}

	private static function parseUrl(url:String):SwitchUrlParts
	{
		final schemeEnd = url.indexOf("://");

		if (schemeEnd < 0)
			throw 'Invalid URL "$url" (missing scheme)';

		final scheme = url.substr(0, schemeEnd).toLowerCase();
		var secure:Bool;

		if (scheme == "https")
			secure = true;
		else if (scheme == "http")
			secure = false;
		else
			throw 'Unsupported URL scheme "$scheme"';

		final rest = url.substr(schemeEnd + 3);
		final pathStart = rest.indexOf("/");
		final authority = pathStart >= 0 ? rest.substr(0, pathStart) : rest;
		var path = pathStart >= 0 ? rest.substr(pathStart) : "/";

		final fragment = path.indexOf("#");

		if (fragment >= 0)
			path = path.substr(0, fragment);

		var host = authority;
		var port = secure ? 443 : 80;
		final colon = authority.lastIndexOf(":");

		if (colon >= 0)
		{
			final portText = authority.substr(colon + 1);

			if (portText.length > 0 && isDigits(portText))
			{
				port = Std.parseInt(portText);
				host = authority.substr(0, colon);
			}
		}

		if (host == "")
			throw 'Invalid URL "$url" (missing host)';

		return {
			secure: secure,
			host: host,
			port: port,
			path: path
		};
	}

	private static function resolveUrl(base:SwitchUrlParts, location:String):String
	{
		if (location.indexOf("://") >= 0)
			return location;

		final defaultPort = base.secure ? 443 : 80;
		var origin = (base.secure ? "https" : "http") + "://" + base.host;

		if (base.port != defaultPort)
			origin += ":" + base.port;

		if (StringTools.startsWith(location, "/"))
			return origin + location;

		var directory = base.path;
		final slash = directory.lastIndexOf("/");
		directory = slash >= 0 ? directory.substr(0, slash + 1) : "/";
		return origin + directory + location;
	}

	private static function verifySha256(path:String, expected:String):Void
	{
		final input = File.read(path);
		var sha = new SwitchSha256();
		final buffer = Bytes.alloc(BUFFER_SIZE);

		try
		{
			while (true)
			{
				var read = 0;

				try
				{
					read = input.readBytes(buffer, 0, buffer.length);
				}
				catch (e:haxe.io.Eof)
				{
					break;
				}

				if (read <= 0)
					break;

				sha.update(buffer, 0, read);
			}
		}
		catch (e:Dynamic)
		{
			input.close();
			throw e;
		}

		input.close();

		final actual = SwitchSha256.hex(sha.digest()).toLowerCase();
		final wanted = StringTools.trim(expected).toLowerCase();

		if (actual != wanted)
			throw 'SHA-256 mismatch: expected $wanted, got $actual';
	}

	private static function isDigits(value:String):Bool
	{
		for (i in 0...value.length)
		{
			final code = value.charCodeAt(i);

			if (code < 48 || code > 57)
				return false;
		}

		return true;
	}
}

package internal.build;

import haxe.io.Bytes;
import sys.net.Address;
import sys.net.Host;
import sys.net.Socket;
import sys.net.UdpSocket;

using StringTools;

/**
 * Discovers a Nintendo Switch running hbmenu's NetLoader on the local network.
 *
 * This is the same UDP handshake nxlink performs when no address is given:
 * broadcast "nxboot" to port 28280 and listen on port 28771 for a reply
 * beginning with "bootnx". Detecting the console here lets `lime run`/`test`
 * report the discovered IP and pass it explicitly to nxlink.
 */
@:noCompletion
final class SwitchDiscovery
{
	// NetLoader ports used by switch-tools' nxlink.
	public static inline final PING_PORT = 28280;
	public static inline final REPLY_PORT = 28771;

	static inline var PING = "nxboot";
	static inline var REPLY = "bootnx";
	static inline var RETRY_TIMEOUT = 0.15;

	/**
	 * Broadcasts a NetLoader ping and returns the first console IP that replies,
	 * or null if no console answers. Never throws: connection/socket failures
	 * are reported as null so the caller can stop before invoking nxlink.
	 */
	public static function discover(?retries:Int = 10):Null<String>
	{
		if (retries <= 0)
		{
			return null;
		}

		var found:Null<String> = null;
		var sendSocket:Null<UdpSocket> = null;
		var recvSocket:Null<UdpSocket> = null;

		try
		{
			sendSocket = new UdpSocket();
			sendSocket.setBroadcast(true);

			recvSocket = new UdpSocket();
			recvSocket.bind(new Host("0.0.0.0"), REPLY_PORT);
			recvSocket.setBlocking(false);

			final ping = Bytes.ofString(PING);
			final broadcast = new Address();
			// Address.host must come from a Host so Neko tags it as an int32.
			broadcast.host = new Host("255.255.255.255").ip;
			broadcast.port = PING_PORT;

			final receiveBuffer = Bytes.alloc(256);
			final from = new Address();

			try
			{
				sendSocket.sendTo(ping, 0, ping.length, broadcast);
			}
			catch (e:Dynamic) {}

			for (attempt in 0...retries)
			{
				if (attempt > 0)
				{
					try
					{
						sendSocket.sendTo(ping, 0, ping.length, broadcast);
					}
					catch (e:Dynamic) {}
				}

				final ready = try
				{
					Socket.select([recvSocket], null, null, RETRY_TIMEOUT);
				}
				catch (e:Dynamic)
				{
					null;
				}

				if (ready == null || ready.read == null || ready.read.length == 0)
				{
					continue;
				}

				try
				{
					final length = recvSocket.readFrom(receiveBuffer, 0, receiveBuffer.length, from);

					if (length >= REPLY.length && receiveBuffer.getString(0, length).startsWith(REPLY))
					{
						found = from.getHost().toString();
						break;
					}
				}
				catch (e:Dynamic) {}
			}
		}
		catch (e:Dynamic) {}

		if (sendSocket != null)
		{
			try
			{
				sendSocket.close();
			}
			catch (e:Dynamic) {}
		}

		if (recvSocket != null)
		{
			try
			{
				recvSocket.close();
			}
			catch (e:Dynamic) {}
		}

		return found;
	}
}

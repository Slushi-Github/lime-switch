package internal.build.commands;

import sys.FileSystem;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import internal.build.SwitchDiscovery;
import internal.build.support.SwitchContext;
import internal.build.support.SwitchProcess;

using StringTools;

/**
	Sends the final NRO to a Switch with devkitPro's `nxlink`.
**/
@:noCompletion
final class SwitchRunner
{
	public static function run(ctx:SwitchContext):Void
	{
		final project = ctx.project;
		final nroPath = Path.combine(ctx.applicationDirectory, project.app.file + ".nro");

		// `--ip=1.2.3.4` reaches the platform as the "ip" target flag; the
		// project file fallback is <config:switch ip="..." />.
		var consoleIP = ctx.targetFlags.get("ip");

		if (consoleIP == null || consoleIP == "")
		{
			consoleIP = project.config.getString("switch.ip");
		}

		if (consoleIP != null)
		{
			consoleIP = consoleIP.trim();
		}

		// nxlink happily accepts anything here and then fails with a DNS or
		// connection error, so reject values that are not a dotted IPv4.
		if (consoleIP != null && consoleIP != "" && !isValidIPv4(consoleIP))
		{
			Log.error('lime-switch: "$consoleIP" is not a valid IPv4 address (expected something like 192.168.1.120)');
			return;
		}

		if (!FileSystem.exists(nroPath))
		{
			Log.error('lime-switch: NRO not found at $nroPath');
			return;
		}

		if (consoleIP == null || consoleIP == "")
		{
			Log.info("Searching for Nintendo Switch running NetLoader...");

			final discovered = SwitchDiscovery.discover();

			if (discovered != null)
			{
				consoleIP = discovered;
				Log.info('Found Nintendo Switch at $consoleIP');
			}
			else
			{
				Log.error("lime-switch: No Nintendo Switch found running NetLoader (open hbmenu and press Y to open the NetLoader, also you can pass --ip=<address>)");
				return;
			}
		}

		final stat = FileSystem.stat(nroPath);
		final sizeMB = Math.round((stat.size / 1024.0 / 1024.0) * 100) / 100;
		final destination = (consoleIP == null || consoleIP == "") ? "???" : consoleIP;

		Log.info('Sending: [${project.app.file}.nro] ($sizeMB MB) to $destination');

		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro == null || devkitPro == "")
		{
			Log.error("lime-switch: DEVKITPRO is not defined");
			return;
		}

		var nxlink = Path.combine(devkitPro, "tools/bin/nxlink");

		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			nxlink += ".exe";
		}

		if (!FileSystem.exists(nxlink))
		{
			Log.error('lime-switch: nxlink not found at $nxlink (install switch-tools)');
			return;
		}

		final arguments = (consoleIP == null || consoleIP == "")
			? ["-s", nroPath]
			: ["-a", consoleIP, nroPath, "-s"];

		Log.info("-----------------------------");

		// hxp throws on a non-zero exit, so the check below would never run.
		final exitCode = SwitchProcess.runCommandExitCode(nxlink, arguments);

		Log.info("-----------------------------");

		// Ctrl+C ends `lime test` by stopping nxlink with SIGINT. That is the
		// expected way out, not a connection failure, so stay quiet about it.
		if (SwitchProcess.wasInterrupted(exitCode))
		{
			return;
		}

		if (exitCode != 0)
		{
			Log.error("lime-switch: nxlink failed (is the console in hbmenu with NetLoader opened?)");
		}
	}

	/**
	 * Returns true for a dotted-quad IPv4 address (0.0.0.0 - 255.255.255.255).
	 * Hostnames and IPv6 literals are rejected on purpose: `--ip` names the
	 * console nxlink should talk to, and a typo there is much easier to spot
	 * here than as a failed transfer.
	**/
	private static function isValidIPv4(value:String):Bool
	{
		final parts = value.split(".");

		if (parts.length != 4)
		{
			return false;
		}

		for (part in parts)
		{
			if (part.length == 0 || part.length > 3)
			{
				return false;
			}

			for (i in 0...part.length)
			{
				final code = part.charCodeAt(i);

				if (code < "0".code || code > "9".code)
				{
					return false;
				}
			}

			final octet = Std.parseInt(part);

			if (octet == null || octet < 0 || octet > 255)
			{
				return false;
			}
		}

		return true;
	}
}

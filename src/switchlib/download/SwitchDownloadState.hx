package switchlib.download;

/**
	Mutable state shared between the download worker and the OpenFL screen.

	Only plain `Int`/`Float`/`String`/`Bool` fields are written by the worker,
	and the screen reads them from `ENTER_FRAME`, so no lock is needed: the
	values are word-sized and a torn read would at worst show one frame of
	stale progress. `generation` makes a retry ignore late writes from the
	previous worker.
**/
@:keep
@:noCompletion
final class SwitchDownloadState
{
	public var phase:SwitchDownloadPhase = Idle;
	public var downloaded:Float = 0;
	public var total:Float = 0;
	public var extractedBytes:Float = 0;
	public var totalBytes:Float = 0;
	public var extractedFiles:Int = 0;
	public var totalFiles:Int = 0;
	public var error:String = null;
	public var generation:Int = 0;

	/** Set by the worker once it has decided the screen has to be shown. **/
	public var showScreen:Bool = false;

	/** Application version whose assets are being updated (Prompt phase). **/
	public var promptVersion:String = null;

	/** SHA-256 of the archive to download, taken from the signature table. **/
	public var pendingSha256:String = null;

	/** Identifies the offered update, used to remember a skipped one. **/
	public var pendingKey:String = null;

	/**
		True only when this run actually extracted/installed the archive, as
		opposed to `Done` meaning "assets were already up to date" or "update
		skipped". Used to decide whether a restart is required.
	**/
	public var installed:Bool = false;

	public function new() {}

	public function reset():Void
	{
		phase = Idle;
		downloaded = 0;
		total = 0;
		extractedBytes = 0;
		totalBytes = 0;
		extractedFiles = 0;
		totalFiles = 0;
		error = null;
		showScreen = false;
		promptVersion = null;
		pendingSha256 = null;
		pendingKey = null;
		installed = false;
	}
}

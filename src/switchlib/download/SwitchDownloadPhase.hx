package switchlib.download;

/**
	Stages of the assets download, shared by the worker and the screen.
**/
@:noCompletion
enum abstract SwitchDownloadPhase(Int)
{
	var Idle = 0;
	/** Fetching the remote signature table and deciding what to do. **/
	var Checking = 1;
	/** An update is available and the user has to confirm it. **/
	var Prompt = 2;
	var Connecting = 3;
	var Downloading = 4;
	var Extracting = 5;
	var Done = 6;
	var Failed = 7;
}

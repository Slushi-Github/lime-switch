package switchlib.download;

import switchlib.macros.SwitchDownloadAssetsMacro;

/**
	Compile-time configuration for the assets download screen.

	The values come from the `LIME_SWITCH_DOWNLOAD_ASSETS_*` defines, baked by
	`SwitchDownloadAssetsMacro`. Only the URL is required; the title has a
	default, and the message, logo and SHA-256 are optional.
**/
@:keep
@:noCompletion
final class SwitchDownloadConfig
{
	public static var url(default, null):String = SwitchDownloadAssetsMacro.getUrl();
	public static var title(default, null):String = SwitchDownloadAssetsMacro.getTitle();
	public static var message(default, null):String = SwitchDownloadAssetsMacro.getMessage();
	public static var sha256(default, null):String = SwitchDownloadAssetsMacro.getSha256();
	public static var logoBase64(default, null):String = SwitchDownloadAssetsMacro.getLogoBase64();
	public static var barColors(default, null):Array<Int> = SwitchDownloadAssetsMacro.getBarColors();

	/** URL of a small text file with the SHA-256 of the current archive. **/
	public static var signatureUrl(default, null):String = SwitchDownloadAssetsMacro.getSignatureUrl();

	/** Name of that file inside `APP_CONTENT`. **/
	public static var signatureFile(default, null):String = SwitchDownloadAssetsMacro.getSignatureFile();

	/** True when an available update may be skipped. **/
	public static var optionalUpdate(default, null):Bool = SwitchDownloadAssetsMacro.isOptional();

	/**
		True when the app has to exit (back to the homebrew menu) after assets
		are installed, so the user restarts it to finish.
	**/
	public static var restartRequired(default, null):Bool = SwitchDownloadAssetsMacro.requiresRestart();
	public static var background(default, null):Int = SwitchDownloadAssetsMacro.getBackground();
	public static var textColor(default, null):Int = SwitchDownloadAssetsMacro.getTextColor();
	public static var errorColor(default, null):Int = SwitchDownloadAssetsMacro.getErrorColor();

	public static inline function hasUrl():Bool
	{
		return url != null && url != "";
	}

	public static inline function hasMessage():Bool
	{
		return message != null && message != "";
	}

	public static inline function hasSha256():Bool
	{
		return sha256 != null && sha256 != "";
	}

	public static inline function hasLogo():Bool
	{
		return logoBase64 != null && logoBase64.length > 0;
	}

	public static inline function hasSignature():Bool
	{
		return signatureUrl != null && signatureUrl != "";
	}
}

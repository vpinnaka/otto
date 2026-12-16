import Foundation

/// What the product is called, in the one place the code takes it from.
///
/// The source keeps its working name, Sweep, in module and type names. Everything
/// a person sees or types comes from here instead: menus, window titles, messages,
/// the command, and the folder the settings live in. Renaming the product is a
/// change to this file and to `Packaging/brand.sh`, which holds the same values
/// for the build scripts. `Scripts/build-app.sh` refuses to build if the two
/// disagree.
public enum Brand {

    /// The name on the app, in menus and in every message.
    public static let name = "Otto"

    /// The command-line tool, as typed in Terminal.
    public static let command = "otto"

    /// The start of every identifier the product owns.
    public static let identifierPrefix = "local.otto"

    /// The app's bundle identifier.
    public static let bundleID = identifierPrefix + "." + name

    /// The folder under `~/Library/Application Support` that holds the settings,
    /// the organizer's undo history and the activity log.
    public static let supportFolder = name

    /// Names a request may be addressed to ("hey otto, …"), in lower case. The
    /// older names are kept so that a habit doesn't stop a request from being read.
    public static let spokenNames = [command, "sweep", "tidy"]
}

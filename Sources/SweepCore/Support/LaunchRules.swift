import Foundation

/// Rules about launch options that are worth keeping away from the code that
/// builds windows, so they can be checked on their own.
public enum LaunchRules {

    /// Why a launch that is driven by scripted steps must not start, or `nil`
    /// if it may.
    ///
    /// Steps given to the real front pages can confirm a review, and so delete,
    /// move and quit things. They are for automated checks, and a check must
    /// never be what does that in the real home folder: such steps need a
    /// pretend one. Steps for the sample data touch nothing, and belong to the
    /// sample-data launch only.
    public static func scriptingProblem(
        isDemo: Bool, hasPretendHome: Bool, hasLiveSteps: Bool, hasDemoSteps: Bool
    ) -> String? {
        if hasLiveSteps, isDemo {
            return "--steps drives the real tools, which --demo doesn't have. Use --demo-steps there."
        }
        if hasLiveSteps, !hasPretendHome {
            return "--steps can carry out a run, so it needs --home with a pretend home folder."
        }
        if hasDemoSteps, !isDemo {
            return "--demo-steps walks the sample data and needs --demo."
        }
        return nil
    }
}

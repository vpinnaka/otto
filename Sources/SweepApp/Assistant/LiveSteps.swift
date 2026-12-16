import AppKit
import SweepCore

/// `--steps "<steps>"`: walks the front pages through some steps, each the same
/// call a button makes, so that a check can follow a review from end to end and
/// take a picture of any screen on the way.
///
/// These can confirm a review, so the launch options accept them only together
/// with `--home` and a pretend home folder (`LaunchRules.scriptingProblem`).
@MainActor
enum LiveSteps {

    static func run(_ script: String, on state: AppState) async {
        let store = state.live
        for raw in script.split(separator: ";") {
            let step = raw.trimmingCharacters(in: .whitespaces)
            guard !step.isEmpty else { continue }
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let name = parts[0].lowercased()
            let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

            switch name {
            case "open":
                if argument == "plan" {
                    store.review(.plan)
                } else if let task = AutomationTask(rawValue: argument) {
                    store.review(.task(task))
                } else {
                    complain("there is no area called “\(argument)”")
                }
            case "wait": await settle(store)
            case "sleep": try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
            case "toggle": toggle(argument, in: store)
            case "untick":
                if case .review(.task(let task)) = store.top {
                    for id in store.live(task) { store.toggle(id, in: task) }
                } else if case .review(.plan) = store.top {
                    for task in store.planPicks { store.togglePlan(task) }
                }
            case "confirm":
                store.confirm()
                await settle(store)
            case "cancel": store.cancelReview()
            case "say":
                store.ask(argument)
            case "type": store.question = argument
            case "press":
                let index = (Int(argument) ?? 1) - 1
                if let buttons = store.chat.messages.last?.buttons, buttons.indices.contains(index) {
                    store.perform(buttons[index].action)
                } else {
                    complain("the last answer has no button \(argument)")
                }
            case "back": store.back()
            case "home", "done": store.goHome()
            case "history": store.show(.history)
            case "chat": store.show(.chat)
            case "result":
                if let latest = store.entries.first { store.show(.result(latest.id)) }
            case "undo":
                if let outcome = store.entries.first?.outcomes.first(where: store.canUndo) {
                    store.undo(outcome)
                    try? await Task.sleep(for: .milliseconds(600))
                    await settle(store)
                } else {
                    complain("the last run has nothing to put back")
                }
            case "reopen":
                if let latest = store.entries.first { store.reopen(latest.id) }
            case "check":
                store.checkNow()
                try? await Task.sleep(for: .milliseconds(300))
                await settle(store)
            case "clear": store.clearConversation()
            case "tab":
                if let tab = PanelTab(rawValue: argument) { state.panelTab = tab }
            case "icon":
                await clickIcon(right: argument == "right")
            case "state":
                // Where things stand, read after the screen has had time to settle
                // (a closing panel still counts as open while it animates).
                note("now: screens=\(store.screenNames) in the box=\(store.question.count) characters \(panelState())")
            case "key":
                if let key = SyntheticInput.Key(rawValue: argument) {
                    let focus = NSApp.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"
                    note("keyboard is with: \(focus)")
                    let sent = SyntheticInput.press(key)
                    try? await Task.sleep(for: .milliseconds(350))
                    note("\(argument) key \(sent ? "pressed" : "not sent, no window has the keyboard"):"
                        + " screens=\(store.screenNames) in the box=\(store.question.count) characters \(panelState())")
                } else {
                    complain("there is no key called “\(argument)”")
                }
            case "keys":
                let sent = SyntheticInput.type(argument)
                try? await Task.sleep(for: .milliseconds(350))
                // The count only: what is typed is never written down.
                note("typed \(argument.count) characters \(sent ? "by key" : "not sent, no window has the keyboard"):"
                    + " in the box=\(store.question.count) characters")
            default:
                complain("there is no step called “\(name)”")
            }
            // Let the screen catch up, as it would between two clicks.
            try? await Task.sleep(for: .milliseconds(120))
        }
        await settle(store)
    }

    /// A row by its id, by its place (`#2`) or by its title (`@Slack`).
    private static func toggle(_ what: String, in store: LiveStore) {
        switch store.top {
        case .review(.plan):
            if let task = AutomationTask(rawValue: what) { store.togglePlan(task) } else { complain("no area “\(what)”") }
        case .review(.task(let task)):
            let rows = store.rows(for: task)
            let row: ReviewRow?
            if what.hasPrefix("#"), let place = Int(what.dropFirst()) {
                row = rows.indices.contains(place - 1) ? rows[place - 1] : nil
            } else if what.hasPrefix("@") {
                row = rows.first { $0.title == String(what.dropFirst()) }
            } else {
                row = rows.first { $0.id == what }
            }
            if let row { store.toggle(row.id, in: task) } else { complain("no row “\(what)” in this review") }
        default:
            complain("no review is open to toggle “\(what)” in")
        }
    }

    /// Waits until nothing is being measured or carried out.
    private static func settle(_ store: LiveStore) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(120))
        try? await Task.sleep(for: .milliseconds(80))
        while clock.now < deadline,
              !store.looking.isEmpty || store.working != nil || store.chat.pendingMessage != nil
                || store.automation.isChecking || store.automation.running != nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// A click on the menu bar icon. A right-click opens a menu that waits for a
    /// choice, so it is read and closed again from here.
    private static func clickIcon(right: Bool) async {
        guard let delegate = NSApp.delegate as? AppDelegate, delegate.clickStatusIcon(right: right) else {
            note("\(right ? "right-click" : "click") on the icon: there is no icon to click")
            return
        }
        try? await Task.sleep(for: .milliseconds(700))
        if right {
            let items = delegate.closeStatusMenu()
            note("right-click on the icon: " + (items.map { "menu [\($0.joined(separator: " | "))]" } ?? "no menu opened"))
            try? await Task.sleep(for: .milliseconds(300))
        } else {
            note("click on the icon: \(panelState())")
        }
    }

    private static func panelState() -> String {
        guard let delegate = NSApp.delegate as? AppDelegate else { return "" }
        return "panel=\(delegate.isPopoverShown ? "open" : "closed")"
    }

    private static func note(_ text: String) {
        Diagnostics.notes.append(text)
    }

    private static func complain(_ text: String) {
        FileHandle.standardError.write(Data("\(Brand.name) --steps: \(text)\n".utf8))
    }
}

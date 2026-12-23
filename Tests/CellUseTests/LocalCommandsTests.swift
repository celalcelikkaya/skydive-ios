import Testing
@testable import CellUse

@Test func simpleRequestsStayOnThePhone() {
    #expect(LocalCommands.parse("Hey Claude, open Spotify please.") == .command(.openApp("spotify")))
    #expect(LocalCommands.parse("Open the Settings app") == .command(.openApp("settings")))
    #expect(LocalCommands.parse("Go home") == .command(.home))
    #expect(LocalCommands.parse("Scroll down.") == .command(.scroll(.down, .large)))
    #expect(LocalCommands.parse("Next page") == .command(.scroll(.right, .large)))
    #expect(LocalCommands.parse("Tap Sign In") == .tapLabel("sign in"))
    #expect(LocalCommands.parse("Type Hello Sam!") == .command(.type("Hello Sam!")))
    #expect(LocalCommands.parse("Stop!") == .stop)
    #expect(LocalCommands.parse("End session") == .endSession)
}

@Test func anythingUnclearGoesToTheAssistant() {
    for request in ["Open Spotify and play some jazz", "Open my last message", "Tap the first one", "Stop the timer",
                    "Scroll down to the reviews", "What's on my screen?", "Type hello and send it", "Open", ""] {
        #expect(LocalCommands.parse(request) == nil, "\(request)")
    }
}

@Test func onlyAClearYesApproves() {
    for reply in ["Yes", "Yes, go ahead.", "Send it", "Evet"] { #expect(LocalCommands.approves(reply), "\(reply)") }
    for reply in ["No", "Yes but change the time", "Wait", "Don't send it", "Maybe", ""] { #expect(!LocalCommands.approves(reply), "\(reply)") }
}

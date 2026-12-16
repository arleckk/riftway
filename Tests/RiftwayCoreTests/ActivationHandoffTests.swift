import Foundation
import Testing
@testable import RiftwayActivation

@Suite struct ActivationHandoffTests {
    @Test func onlyTheGameJustStarted() {
        let start = Date(timeIntervalSince1970: 1000)
        let armed = [ActivationHandoff.key("/Bottles/one/prefix"): start]
        func accepts(_ prefix: String?, after seconds: TimeInterval) -> Bool {
            ActivationHandoff.accepts(prefix: prefix, armed: armed, now: start.addingTimeInterval(seconds))
        }
        #expect(accepts("/Bottles/one/prefix", after: 8))
        #expect(accepts("/Bottles/one/prefix/", after: 8))
        #expect(!accepts("/Bottles/two/prefix", after: 8))
        #expect(!accepts("/Bottles/one/prefix", after: ActivationHandoff.window + 1))
        #expect(!accepts("", after: 8))
        #expect(!accepts(nil, after: 8))
    }
}

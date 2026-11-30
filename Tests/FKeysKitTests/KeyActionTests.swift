import Testing
@testable import FKeysKit

@Test func elevenKeysWithUniqueCIDs() {
    #expect(MXKeysMini.keys.count == 11)
    #expect(Set(MXKeysMini.keys.map(\.cid)).count == 11)
}

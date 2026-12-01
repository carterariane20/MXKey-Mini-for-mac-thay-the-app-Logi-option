import Testing
@testable import MXKeyKit

@Test func elevenKeysWithUniqueCIDs() {
    #expect(MXKeysMini.keys.count == 11)
    #expect(Set(MXKeysMini.keys.map(\.cid)).count == 11)
}

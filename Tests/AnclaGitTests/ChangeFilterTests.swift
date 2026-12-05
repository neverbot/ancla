import AnclaGit
import Testing

@Suite struct ChangeFilterTests {
    @Test(arguments: [
        ("alpha.md", true),
        ("dir/alpha.md", true),
        (".alpha.md.123.tmp", false),
        ("dir/.alpha.md.4294967295.tmp", false),
        (".DS_Store", false),
        ("dir/.DS_Store", false),
        (".gitignore", true),
        (".alpha.tmp", true),
        ("alpha.md.123.tmp", true),
        (".alpha.md.12a.tmp", true),
        ("..123.tmp", true),
        (".alpha.md..tmp", true),
        ("dir.DS_Store", true),
    ])
    func eligibility(path: String, eligible: Bool) {
        #expect(ChangeFilter.isEligible(path) == eligible)
    }
}

import AnclaGit
import CLibgit2
import CLibgit2Options
import Foundation
import Testing

@Suite struct GitRuntimeTests {
    @Test func startIsRepeatable() throws {
        try GitRuntime.start()
        try GitRuntime.start()
    }

    @Test(arguments: [GIT_CONFIG_LEVEL_SYSTEM, GIT_CONFIG_LEVEL_XDG, GIT_CONFIG_LEVEL_GLOBAL, GIT_CONFIG_LEVEL_PROGRAMDATA])
    func configOutsideTheFolderIsNeverSearched(level: git_config_level_t) throws {
        try GitRuntime.start()
        var buffer = git_buf()
        defer { git_buf_dispose(&buffer) }
        try GitError.check(ancla_git_opts_get_search_path(level.rawValue, &buffer))
        let path = buffer.ptr.map { String(cString: $0) } ?? ""
        #expect(path == "")
    }

    @Test func ownerValidationStaysOn() throws {
        try GitRuntime.start()
        var enabled: Int32 = 0
        try GitError.check(ancla_git_opts_get_int(Int32(GIT_OPT_GET_OWNER_VALIDATION.rawValue), &enabled))
        #expect(enabled == 1)
    }

    /// The addresses point at a closed local port, so a transport that was not refused would fail without leaving
    /// the machine, and with a different message.
    @Test(arguments: [
        "http://127.0.0.1:9/notes.git",
        "HTTP://127.0.0.1:9/notes.git",
        "git://127.0.0.1:9/notes.git",
        "https://127.0.0.1:9/notes.git",
    ])
    func networkTransportsOfTheLibraryAreRefused(url: String) throws {
        try GitRuntime.start()
        var remote: OpaquePointer?
        try GitError.check(git_remote_create_detached(&remote, url))
        defer { git_remote_free(remote) }
        let error = #expect(throws: GitError.self) {
            try GitError.check(git_remote_connect(remote, GIT_DIRECTION_FETCH, nil, nil, nil))
        }
        #expect(error?.kind == .unsupportedRemote)
        #expect(error?.message == GitRuntime.refusedTransportMessage)
    }

    @Test func localRemotesStillWork() throws {
        let scratch = try Scratch()
        let bare = scratch.path("remote.git")
        try Fixture.initRepository(at: bare, bare: true)
        var remote: OpaquePointer?
        try GitError.check(git_remote_create_detached(&remote, bare.path))
        defer { git_remote_free(remote) }
        try GitError.check(git_remote_connect(remote, GIT_DIRECTION_FETCH, nil, nil, nil))
        git_remote_disconnect(remote)
    }
}

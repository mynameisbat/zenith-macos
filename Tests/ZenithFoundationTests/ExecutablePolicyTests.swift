import Foundation
import Testing
import ZenithFoundation

@Suite("Executable policy")
struct ExecutablePolicyTests {
    @Test("Listed programs pass", arguments: [
        "/bin/sh", "/usr/bin/env", "/usr/bin/perl", "/usr/sbin/networksetup", "/opt/homebrew/bin/brew", "/usr/local/bin/brew"
    ])
    func listed(path: String) throws {
        try ExecutablePolicy.standard.validate(path)
    }

    @Test("Anything else is refused, with the reason", arguments: [
        ("sh", "security.executable_not_absolute"),
        ("", "security.executable_not_absolute"),
        ("bin/sh", "security.executable_not_absolute"),
        ("/usr/bin/../bin/env", "security.executable_parent_reference"),
        ("/bin/sh/..", "security.executable_parent_reference"),
        ("/usr/bin/envy", "security.executable_not_listed"),
        ("/usr/bin", "security.executable_not_listed"),
        ("/bin/sh/", "security.executable_not_listed"),
        ("//bin/sh", "security.executable_not_listed"),
        ("/bin/./sh", "security.executable_not_listed"),
        ("/BIN/SH", "security.executable_not_listed"),
        ("/tmp/brew", "security.executable_not_listed"),
    ])
    func refused(path: String, code: String) {
        let error = #expect(throws: ExecutablePolicyError.self) { try ExecutablePolicy.standard.validate(path) }
        #expect(error?.code == code)
        #expect(error?.privateDetail == path)
    }

    @Test("The live runners answer a refused program like one that did not launch")
    func runners() async {
        let nothing = ExecutablePolicy(allowedPaths: [])
        #expect(SystemCommand.runner(policy: nothing)("/bin/echo", ["hi"]) == nil)
        #expect(SystemCommand.processRunner("/bin/echo", ["hi"]) == nil)
        #expect(await StreamingCommand.runner(policy: nothing)("/bin/echo", [], CommandCancellation()) { _ in } == nil)
        #expect(await StreamingCommand.processRunner("/bin/echo", [], CommandCancellation()) { _ in } == nil)

        let echo = ExecutablePolicy(allowedPaths: ["/bin/echo"])
        #expect(SystemCommand.runner(policy: echo)("/bin/echo", ["hi"])?.output == "hi\n")
        let streamed = await StreamingCommand.runner(policy: echo)("/bin/echo", ["hi"], CommandCancellation()) { _ in }
        #expect(streamed?.output == "hi\n")
    }
}

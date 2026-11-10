import XCTest
@testable import XiaokeBar

final class InheritedEnvTests: XCTestCase {
    func testSessionVars() {
        XCTAssertTrue(InheritedEnv.isSessionVar("CLAUDE_CONFIG_DIR"))
        XCTAssertTrue(InheritedEnv.isSessionVar("CLAUDECODE"))
        XCTAssertTrue(InheritedEnv.isSessionVar("CLAUDE_CODE_SESSION_ID"))
        XCTAssertTrue(InheritedEnv.isSessionVar("AI_AGENT"))
        XCTAssertFalse(InheritedEnv.isSessionVar("PATH"))
        XCTAssertFalse(InheritedEnv.isSessionVar("CODEX_HOME"))
        XCTAssertFalse(InheritedEnv.isSessionVar("ANTHROPIC_API_KEY"))
    }

    /// 带着 claude2 的配置目录启动后，清理完子进程里看不到它
    func testScrubRemovesFromChildren() {
        setenv("CLAUDE_CONFIG_DIR", "/tmp/fake-claude-b", 1)
        setenv("XIAOKE_KEEP_ME", "1", 1)
        InheritedEnv.scrub()
        let r = Shell.run("/usr/bin/env", [], timeout: 5)
        XCTAssertFalse(r.out.contains("CLAUDE_CONFIG_DIR="))
        XCTAssertTrue(r.out.contains("XIAOKE_KEEP_ME=1"))
        unsetenv("XIAOKE_KEEP_ME")
    }
}

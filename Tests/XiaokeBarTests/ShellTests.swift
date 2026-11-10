import XCTest
@testable import XiaokeBar

/// 子进程输出很多或一直不退出时，Shell.run 必须按时返回（曾因 security -i 写满管道卡死 11 小时，额度停止刷新）
final class ShellTests: XCTestCase {
    func testLotsOfStderrDoesNotHang() {
        let t0 = Date()
        let r = Shell.run("/bin/sh", ["-c", "head -c 300000 /dev/zero >&2; echo ok"], timeout: 5)
        XCTAssertEqual(r.status, 0)
        XCTAssertEqual(r.out.trimmingCharacters(in: .whitespacesAndNewlines), "ok")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
    }

    func testLargeStdoutIsReadFully() {
        let r = Shell.run("/bin/sh", ["-c", "head -c 300000 /dev/zero | tr '\\0' a"], timeout: 5)
        XCTAssertEqual(r.out.count, 300000)
    }

    func testStuckCommandTimesOut() {
        let t0 = Date()
        let r = Shell.run("/bin/sleep", ["30"], timeout: 1)
        XCTAssertEqual(r.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
    }

    func testStdinVariantWithNoisyOutputDoesNotHang() {
        let t0 = Date()
        let status = Shell.run("/bin/sh", ["-c", "cat >/dev/null; head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2"], stdin: "hello\n", timeout: 5)
        XCTAssertEqual(status, 0)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
    }

    func testStdinVariantTimesOut() {
        let t0 = Date()
        XCTAssertEqual(Shell.run("/bin/sleep", ["30"], stdin: "", timeout: 1), -1)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
    }
}

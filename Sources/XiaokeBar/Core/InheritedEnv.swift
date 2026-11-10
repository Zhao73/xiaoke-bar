import Foundation

/// 小克有时是从某个 Claude Code 会话里启动的（比如在 claude2 的窗口里执行了安装脚本），
/// 这时它会继承那个会话的环境变量，其中 CLAUDE_CONFIG_DIR 决定 claude 用哪个账号登录。
/// 小克开出来的终端（iPhone 远程终端、共享终端）又会继承小克的环境，
/// 结果在里面敲 `claude` 实际跑的是 claude2，额度也扣在 claude2 上。
/// 所以启动时把这些「属于别的会话」的变量清掉；用户自己在 .zshrc 里写的设置，登录 shell 会重新读进来。
enum InheritedEnv {
    /// 是不是某个 Claude Code 会话留下来的变量
    static func isSessionVar(_ name: String) -> Bool {
        name == "CLAUDECODE" || name == "AI_AGENT" || name.hasPrefix("CLAUDE_")
    }

    /// 从小克自己的进程环境里删掉（之后开的所有子进程都不会再带上）
    static func scrub() {
        for name in ProcessInfo.processInfo.environment.keys where isSessionVar(name) {
            unsetenv(name)
        }
    }
}

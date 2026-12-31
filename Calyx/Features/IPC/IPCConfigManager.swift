// IPCConfigManager.swift
// Calyx
//
// Coordinates IPC config registration across Claude Code, Codex, OpenCode,
// Hermes, Grok, and MomongaCode, collecting results independently so one failure does not
// block the others.

import Foundation

// MARK: - ConfigStatus

enum ConfigStatus: Sendable {
    case success
    case skipped(reason: String)
    case failed(Error)
}

// MARK: - IPCConfigResult

struct IPCConfigResult: Sendable {
    let claudeCode: ConfigStatus
    let codex: ConfigStatus
    let openCode: ConfigStatus
    let hermes: ConfigStatus
    let grok: ConfigStatus
    let momonga: ConfigStatus
    let omp: ConfigStatus
    let codeBuddy: ConfigStatus
    let dsh: ConfigStatus

    init(
        claudeCode: ConfigStatus,
        codex: ConfigStatus,
        openCode: ConfigStatus,
        hermes: ConfigStatus,
        grok: ConfigStatus,
        momonga: ConfigStatus,
        omp: ConfigStatus = .skipped(reason: "not installed"),
        codeBuddy: ConfigStatus = .skipped(reason: "not installed"),
        dsh: ConfigStatus = .skipped(reason: "not installed")
    ) {
        self.claudeCode = claudeCode
        self.codex = codex
        self.openCode = openCode
        self.hermes = hermes
        self.grok = grok
        self.momonga = momonga
        self.omp = omp
        self.codeBuddy = codeBuddy
        self.dsh = dsh
    }

    /// Every axis paired with the label rendered for it, in print order.
    /// `anySucceeded` and `issueMessages` both derive from this, and so
    /// does `AgentIPCRowResolver`'s rendering of this result -- a newly
    /// supported agent CLI is added here once, not separately in each of
    /// those.
    var axes: [(name: String, status: ConfigStatus)] {
        [
            ("Claude Code config", claudeCode),
            ("Codex config", codex),
            ("OpenCode config", openCode),
            ("Hermes config", hermes),
            ("Grok config", grok),
            ("MomongaCode config", momonga),
            ("Oh My Pi config", omp),
            ("CodeBuddy Code config", codeBuddy),
            ("DeepSeek Harness config", dsh),
        ]
    }

    var anySucceeded: Bool {
        for axis in axes {
            if case .success = axis.status { return true }
        }
        return false
    }

    /// One `"<name>: <localizedDescription>"` line per `.failed` axis.
    /// `[]` when no axis failed. Mirrors `AgentHooksResult.issueMessages`.
    var issueMessages: [String] {
        axes.compactMap { name, status in
            guard case .failed(let error) = status else { return nil }
            return "\(name): \(error.localizedDescription)"
        }
    }
}

// MARK: - IPCConfigManager

struct IPCConfigManager: Sendable {

    // MARK: - Public API

    /// Enables IPC MCP server config in Claude Code, Codex, OpenCode, Hermes, Grok, and MomongaCode config files.
    /// Each tool is handled independently — one failing does not prevent the others.
    ///
    /// First installs `calyx-mcp-headers` into
    /// `AgentHookScript.defaultInstallDirectory` and points Claude Code and
    /// Codex at it, so a renewed token reaches them without a rewrite. If
    /// the install fails, that is logged and both get the baked-in
    /// `Authorization` form instead; no axis reports it, since IPC still
    /// works. Grok gets `bearer_token_file` only when `grokVersion`
    /// supports it (>= 1.0.52); an unknown or older version keeps the
    /// baked-in form. The default argument runs `grok --version` once per
    /// call.
    static func enableIPC(
        port: Int, token: String, grokVersion: GrokCLIVersion? = GrokCLIVersion.detect()
    ) -> IPCConfigResult {
        let helperInstall = Result {
            try MCPHeadersHelperScript.install(toDirectory: AgentHookScript.defaultInstallDirectory)
        }
        let helperPath: String?
        switch helperInstall {
        case .success(let path):
            helperPath = path
        case .failure(let error):
            NSLog("Calyx: installing %@ failed, using the baked-in Authorization header: %@",
                  MCPHeadersHelperScript.fileName, error.localizedDescription)
            helperPath = nil
        }
        let bearerFilePath: String? = grokVersion?.supportsBearerTokenFile == true
            ? AgentEndpointFile.bearerFilePath(directory: AgentEndpointFile.defaultDirectory, port: port)
            : nil

        let claudeCode = enableClaudeCode(port: port, token: token, headersHelperPath: helperPath)
        let codex = enableCodex(port: port, token: token, headersHelperPath: helperPath)
        let openCode = enableOpenCode(port: port, token: token)
        let hermes = enableHermes(port: port, token: token)
        let grok = enableGrok(port: port, token: token, bearerTokenFilePath: bearerFilePath)
        let momonga = enableMomonga(port: port, token: token, headersHelper: helperInstall)
        let omp = enableOmp(port: port, token: token, headersHelperPath: helperPath)
        let codeBuddy = enableCodeBuddy(port: port, token: token)
        let dsh = enableDsh(port: port, token: token)
        return IPCConfigResult(
            claudeCode: claudeCode,
            codex: codex,
            openCode: openCode,
            hermes: hermes,
            grok: grok,
            momonga: momonga,
            omp: omp,
            codeBuddy: codeBuddy,
            dsh: dsh
        )
    }

    /// Disables IPC MCP server config in all supported agent CLI config files.
    /// Does not check directory existence: the individual managers handle missing files as no-ops.
    static func disableIPC() -> IPCConfigResult {
        let claudeCode = disableClaudeCode()
        let codex = disableCodex()
        let openCode = disableOpenCode()
        let hermes = disableHermes()
        let grok = disableGrok()
        let momonga = disableMomonga()
        let omp = disableOmp()
        let codeBuddy = disableCodeBuddy()
        let dsh = disableDsh()
        // Last: the configs that referenced the helper are gone by now.
        MCPHeadersHelperScript.remove(fromDirectory: AgentHookScript.defaultInstallDirectory)
        return IPCConfigResult(
            claudeCode: claudeCode,
            codex: codex,
            openCode: openCode,
            hermes: hermes,
            grok: grok,
            momonga: momonga,
            omp: omp,
            codeBuddy: codeBuddy,
            dsh: dsh
        )
    }

    /// Returns whether IPC is currently enabled in each tool's config.
    static func isIPCEnabled() -> (
        claudeCode: Bool,
        codex: Bool,
        openCode: Bool,
        hermes: Bool,
        grok: Bool,
        momonga: Bool,
        omp: Bool,
        codeBuddy: Bool,
        dsh: Bool
    ) {
        (
            claudeCode: ClaudeConfigManager.isIPCEnabled(),
            codex: CodexConfigManager.isIPCEnabled(),
            openCode: OpenCodeConfigManager.isIPCEnabled(),
            hermes: HermesConfigManager.isIPCEnabled(),
            grok: GrokConfigManager.isIPCEnabled(),
            momonga: MomongaConfigManager.isIPCEnabled(),
            omp: OmpConfigManager.isIPCEnabled(),
            codeBuddy: CodeBuddyConfigManager.isIPCEnabled(),
            dsh: DshConfigManager.isIPCEnabled()
        )
    }

    // MARK: - Private: Claude Code

    private static func enableClaudeCode(port: Int, token: String, headersHelperPath: String?) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.claudeConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try ClaudeConfigManager.enableIPC(port: port, token: token, headersHelperPath: headersHelperPath)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableClaudeCode() -> ConfigStatus {
        do {
            try ClaudeConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: Codex

    private static func enableCodex(port: Int, token: String, headersHelperPath: String?) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.codexConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try CodexConfigManager.enableIPC(port: port, token: token, headersHelperPath: headersHelperPath)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableCodex() -> ConfigStatus {
        do {
            try CodexConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: OpenCode

    private static func enableOpenCode(port: Int, token: String) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.openCodeConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try OpenCodeConfigManager.enableIPC(port: port, token: token)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableOpenCode() -> ConfigStatus {
        do {
            try OpenCodeConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: Hermes

    private static func enableHermes(port: Int, token: String) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.hermesConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try HermesConfigManager.enableIPC(port: port, token: token)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableHermes() -> ConfigStatus {
        do {
            try HermesConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: Grok

    private static func enableGrok(port: Int, token: String, bearerTokenFilePath: String?) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.grokConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try GrokConfigManager.enableIPC(port: port, token: token, bearerTokenFilePath: bearerTokenFilePath)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableGrok() -> ConfigStatus {
        do {
            try GrokConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func enableMomonga(
        port: Int, token: String, headersHelper: Result<String, Error>
    ) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.momongaConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try MomongaConfigManager.enableIPC(port: port, token: token, headersHelperPath: headersHelper.get())
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableMomonga() -> ConfigStatus {
        do {
            try MomongaConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: Oh My Pi (omp)

    private static func enableOmp(port: Int, token: String, headersHelperPath: String?) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.ompConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try OmpConfigManager.enableIPC(port: port, token: token, headersHelperPath: headersHelperPath)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableOmp() -> ConfigStatus {
        do {
            try OmpConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: CodeBuddy Code

    private static func enableCodeBuddy(port: Int, token: String) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.codeBuddyConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try CodeBuddyConfigManager.enableIPC(port: port, token: token)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableCodeBuddy() -> ConfigStatus {
        do {
            try CodeBuddyConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }

    // MARK: - Private: DeepSeek Harness (dsh)

    private static func enableDsh(port: Int, token: String) -> ConfigStatus {
        guard ConfigFileUtils.directoryExists(at: AgentToolPaths.dshConfigDirectory) else {
            return .skipped(reason: "not installed")
        }
        do {
            try DshConfigManager.enableIPC(port: port, token: token)
            return .success
        } catch {
            return .failed(error)
        }
    }

    private static func disableDsh() -> ConfigStatus {
        do {
            try DshConfigManager.disableIPC()
            return .success
        } catch {
            return .failed(error)
        }
    }
}

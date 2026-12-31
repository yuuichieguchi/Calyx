// DshPluginManager.swift
// Calyx
//
// Manages DeepSeek Harness's local Cordis monitor/approval plugin:
//   1. `~/.dsh/calyx-agent-monitor.mjs` (Calyx-owned ESM plugin, 0600)
//   2. `# BEGIN CALYX HOOKS` ... `# END CALYX HOOKS` in
//      `~/.dsh/cordis.patch.yml` (shared user patch file, mode: nil),
//      inserting the absolute path of `calyx-agent-monitor.mjs` into
//      every DSH profile.

import Foundation

enum DshPluginManagerError: Error, LocalizedError {
    case directoryNotFound

    var errorDescription: String? {
        switch self {
        case .directoryNotFound:
            return "The ~/.dsh/ directory does not exist"
        }
    }
}

enum DshPluginManager: Sendable {

    // MARK: - Constants

    static let fileName = "calyx-agent-monitor.mjs"
    static let beginLine = "# BEGIN CALYX HOOKS (managed by Calyx, do not edit)"
    static let endLine = "# END CALYX HOOKS"

    private static let pluginEntryID = "calyx-agent-monitor"
    private static let ownedItemIDs: Set<String> = [pluginEntryID]

    private static let markerEditor = MarkerConfigDocumentEditor(
        beginLine: beginLine,
        endLine: endLine,
        isOwnBodyLine: { doc, index in
            isOwnBodyLine(DshPatchDocument.lineString(doc, index))
        },
        foreignBodyBytes: { doc, bodyLines in
            DshPatchDocument.foreignInsertItemsBytes(in: doc, bodyLines: bodyLines, ownedItemIDs: ownedItemIDs)
        }
    )

    static let scriptBody: String = """
    // calyx-agent-monitor.mjs
    // Installed by Calyx (DshPluginManager). Do not edit by hand:
    // reinstalling Calyx's AI Agent IPC support overwrites this file.
    //
    // Pure Node ESM Cordis plugin loaded via `$DSH_HOME/cordis.patch.yml`.
    // Bridges DeepSeek Harness agent/session/subagent lifecycle events to
    // Calyx's Agents sidebar and answers `approval/request` waterfall prompts
    // through Calyx's Approval Inbox.

    import { spawnSync } from "node:child_process";
    import { readFile, stat } from "node:fs/promises";

    export const name = "calyx-agent-monitor";

    export function apply(ctx) {
      const calyxPaneID = process.env.CALYX_SESSION_ID || process.env.CALYX_SURFACE_ID;
      const herdrPaneID = process.env.HERDR_PANE_ID;
      if (!calyxPaneID || herdrPaneID) {
        return;
      }

      const endpointPath =
        process.env.CALYX_ENDPOINT_FILE ?? \(AgentEndpointFile.javascriptFallbackPathExpression);
      let cachedEndpoint = null;
      let cachedEndpointMtimeMs = null;

      async function loadEndpoint() {
        const stats = await stat(endpointPath);
        if (cachedEndpoint && stats.mtimeMs === cachedEndpointMtimeMs) {
          return cachedEndpoint;
        }
        const endpoint = JSON.parse(await readFile(endpointPath, "utf8"));
        cachedEndpoint = endpoint;
        cachedEndpointMtimeMs = stats.mtimeMs;
        return endpoint;
      }

      \(AgentEndpointFile.javascriptLiveEndpoint)

      function calyxHeaders(endpoint) {
        return {
          "Authorization": `Bearer ${endpoint.token}`,
          "X-Calyx-Surface-ID": calyxPaneID,
          "X-Calyx-Agent-Kind": "\(AgentEntry.dshKind)",
          "Content-Type": "application/json",
        };
      }

      const childSessions = new Map();
      const pausedAgents = new Map();
      const toolCalls = new Map();

      function rememberToolCall(callId, entry) {
        if (!callId) return;
        if (toolCalls.size >= 512) {
          const oldest = toolCalls.keys().next().value;
          if (oldest !== undefined) toolCalls.delete(oldest);
        }
        toolCalls.set(callId, entry);
      }

      function cleanupAgentState(sessionId) {
        pausedAgents.delete(sessionId);
        for (const [callId, entry] of toolCalls) {
          if (entry.sessionId === sessionId) {
            toolCalls.delete(callId);
          }
        }
      }

      function detectSubagentFromSession(session) {
        const sid = session?.id ? String(session.id) : "";
        if (!sid) return false;
        if (childSessions.has(sid)) return true;
        const meta = session?.header?.meta ?? session?.meta;
        if (meta?.parentSession && meta?.origin !== "side") {
          childSessions.set(sid, String(meta.agentPreset || meta.origin || "subagent"));
          return true;
        }
        return false;
      }

      function resolveCwd(agentOrSession) {
        const session = agentOrSession?.session ?? agentOrSession;
        const meta = session?.header?.meta ?? session?.meta;
        if (typeof meta?.cwd === "string" && meta.cwd.length > 0) {
          return meta.cwd;
        }
        return process.cwd();
      }

      function buildPayload(hookEventName, sessionId, isChild, cwd, extra = {}) {
        if (isChild) {
          return {
            hook_event_name: hookEventName,
            agent_id: sessionId,
            agent_type: childSessions.get(sessionId) || "subagent",
            cwd,
            ...extra,
          };
        }
        return {
          hook_event_name: hookEventName,
          session_id: sessionId,
          cwd,
          ...extra,
        };
      }

      async function postEvent(payload) {
        try {
          const endpoint = await loadEndpoint();
          if (!liveEndpoint(endpoint)) {
            return;
          }
          await fetch(`http://127.0.0.1:${endpoint.port}/agent-event`, {
            method: "POST",
            headers: calyxHeaders(endpoint),
            body: JSON.stringify(payload),
            signal: AbortSignal.timeout(2000),
          });
        } catch {
          // Never let a failed state ping disturb DeepSeek Harness.
        }
      }

      ctx.on("subagent/start", (info) => {
        const childId = info?.id ? String(info.id) : "";
        if (!childId) return;
        const agentType = typeof info?.provider === "string" && info.provider.length > 0
          ? info.provider
          : "subagent";
        childSessions.set(childId, agentType);
        void postEvent({
          hook_event_name: "SubagentStart",
          agent_id: childId,
          agent_type: agentType,
          cwd: process.cwd(),
        });
      });

      ctx.on("subagent/end", (info) => {
        const childId = info?.id ? String(info.id) : "";
        if (!childId) return;
        const agentType = childSessions.get(childId) || "subagent";
        childSessions.delete(childId);
        cleanupAgentState(childId);
        void postEvent({
          hook_event_name: "SubagentStop",
          agent_id: childId,
          agent_type: agentType,
          cwd: process.cwd(),
        });
      });

      // `agent/created` is a serial Cordis event: never await network I/O
      // or throw from it so agent creation cannot be delayed or vetoed.
      ctx.on("agent/created", ({ agent }) => {
        const sid = agent?.id ? String(agent.id) : "";
        if (!sid) return;
        if (detectSubagentFromSession(agent.session)) {
          return;
        }
        void postEvent(buildPayload("SessionStart", sid, false, resolveCwd(agent)));
      });

      ctx.on("agent/status", ({ agent, status }) => {
        const sid = agent?.id ? String(agent.id) : "";
        if (!sid) return;
        const isChild = detectSubagentFromSession(agent.session);
        if (isChild) return;
        if (status === "running") {
          void postEvent(buildPayload("UserPromptSubmit", sid, false, resolveCwd(agent)));
        } else if (status === "idle") {
          const pauses = pausedAgents.get(sid);
          if (!pauses || pauses.size === 0) {
            void postEvent(buildPayload("Stop", sid, false, resolveCwd(agent)));
          }
        }
      });

      ctx.on("agent/paused", ({ agent, id }) => {
        const sid = agent?.id ? String(agent.id) : "";
        if (!sid) return;
        let pauses = pausedAgents.get(sid);
        if (!pauses) {
          pauses = new Set();
          pausedAgents.set(sid, pauses);
        }
        const wasEmpty = pauses.size === 0;
        pauses.add(String(id ?? "pause"));
        if (wasEmpty) {
          const isChild = detectSubagentFromSession(agent.session);
          void postEvent(buildPayload("\(ApprovalHookEvent.name)", sid, isChild, resolveCwd(agent)));
        }
      });

      ctx.on("agent/resumed", ({ agent, id }) => {
        const sid = agent?.id ? String(agent.id) : "";
        if (!sid) return;
        const pauses = pausedAgents.get(sid);
        if (!pauses) return;
        pauses.delete(String(id ?? "pause"));
        if (pauses.size === 0) {
          pausedAgents.delete(sid);
          const isChild = detectSubagentFromSession(agent.session);
          const nextEvent = agent?.status === "idle" ? "Stop" : "PostToolUse";
          if (!isChild || nextEvent !== "Stop") {
            void postEvent(buildPayload(nextEvent, sid, isChild, resolveCwd(agent)));
          }
        }
      });

      ctx.on("agent/disposed", ({ agent }) => {
        const sid = agent?.id ? String(agent.id) : "";
        if (!sid) return;
        const wasChild = childSessions.has(sid);
        const agentType = childSessions.get(sid) || "subagent";
        childSessions.delete(sid);
        cleanupAgentState(sid);
        if (wasChild) {
          void postEvent({
            hook_event_name: "SubagentStop",
            agent_id: sid,
            agent_type: agentType,
            cwd: resolveCwd(agent),
          });
        } else {
          void postEvent(buildPayload("SessionEnd", sid, false, resolveCwd(agent)));
        }
      });

      ctx.on("session/event", (session, event) => {
        const sid = session?.id ? String(session.id) : "";
        if (!sid || !event?.type) return;
        const isChild = detectSubagentFromSession(session);
        const cwd = resolveCwd(session);

        if (event.type === "tool/call") {
          const toolName = typeof event.data?.name === "string" ? event.data.name : "";
          if (!toolName) return;
          let toolInput = {};
          if (typeof event.data?.arguments === "string") {
            try {
              const parsed = JSON.parse(event.data.arguments);
              if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                toolInput = parsed;
              }
            } catch {}
          }
          if (event.data?.callId) {
            rememberToolCall(String(event.data.callId), { sessionId: sid, toolName, toolInput });
          }
          void postEvent(buildPayload("PreToolUse", sid, isChild, cwd, {
            tool_name: toolName,
            tool_input: toolInput,
          }));
        } else if (event.type === "tool/result") {
          const callId = event.data?.message?.toolCallId ?? event.data?.callId;
          const cached = callId ? toolCalls.get(String(callId)) : undefined;
          if (callId) {
            toolCalls.delete(String(callId));
          }
          const isError = event.data?.message?.isError === true;
          const extra = cached
            ? { tool_name: cached.toolName, tool_input: cached.toolInput }
            : {};
          void postEvent(buildPayload(
            isError ? "PostToolUseFailure" : "PostToolUse",
            sid,
            isChild,
            cwd,
            extra
          ));
        }
      });

      ctx.on("approval/request", async (req, next) => {
        if (req?.signal?.aborted) {
          return "cancelled";
        }
        let endpoint;
        try {
          endpoint = await loadEndpoint();
          if (!liveEndpoint(endpoint)) {
            return next();
          }
        } catch {
          return next();
        }

        const agent = req?.agent;
        const sid = agent?.id ? String(agent.id) : "";
        const callId = req?.callId ? String(req.callId) : "";
        const cached = callId ? toolCalls.get(callId) : undefined;
        const toolName = typeof req?.toolName === "string" && req.toolName.length > 0
          ? req.toolName
          : (cached?.toolName || "tool");
        const toolInput = cached?.toolInput ?? (typeof req?.reason === "string" ? { reason: req.reason } : {});

        let answer;
        try {
          const timeoutSignal = AbortSignal.timeout(\(ApprovalHookTiming.curlTimeoutSeconds * 1000));
          const signal = req?.signal
            ? AbortSignal.any([req.signal, timeoutSignal])
            : timeoutSignal;
          const response = await fetch(`http://127.0.0.1:${endpoint.port}/approval-request`, {
            method: "POST",
            headers: calyxHeaders(endpoint),
            body: JSON.stringify({
              hook_event_name: "\(ApprovalHookEvent.name)",
              session_id: sid || undefined,
              cwd: resolveCwd(agent),
              tool_name: toolName,
              tool_input: toolInput,
            }),
            signal,
          });
          if (response.status !== 200) {
            return next();
          }
          const text = await response.text();
          answer = text ? JSON.parse(text) : null;
        } catch {
          if (req?.signal?.aborted) {
            return "cancelled";
          }
          return next();
        }

        if (req?.signal?.aborted) {
          return "cancelled";
        }
        if (answer?.decision === "allow") {
          return "allowed-once";
        }
        if (answer?.decision === "deny") {
          return "rejected";
        }
        return next();
      });
    }
    """

    // MARK: - Public API

    @discardableResult
    static func install(configDirectory: String? = nil) throws -> String {
        let dir = configDirectory ?? defaultConfigDirectory
        let rawPluginPath = (dir as NSString).appendingPathComponent(fileName)
        let resolvedPluginPath = try ConfigFileUtils.resolveConfigPath(rawPluginPath)
        let pluginParent = (resolvedPluginPath as NSString).deletingLastPathComponent

        let rawPatchPath = (dir as NSString).appendingPathComponent("cordis.patch.yml")
        let resolvedPatchPath = try ConfigFileUtils.resolveConfigPath(rawPatchPath)
        let patchParent = (resolvedPatchPath as NSString).deletingLastPathComponent

        guard ConfigFileUtils.directoryExists(at: pluginParent),
              ConfigFileUtils.directoryExists(at: patchParent) else {
            throw DshPluginManagerError.directoryNotFound
        }

        let pluginPathScalar = try DshPatchDocument.yamlSingleQuotedScalar(resolvedPluginPath)
        let patchBody = managedBlockBody(pluginPathScalar: pluginPathScalar)

        // Write the ESM plugin file first so `cordis.patch.yml` never
        // points at a file that has not been written yet.
        let pluginData = Data(scriptBody.utf8)
        try ConfigFileUtils.withExclusiveConfig(path: rawPluginPath, mode: 0o600, restoreModeOnNoWrite: true) { _ in
            pluginData
        }

        // mode: nil: this hooks block carries no secret, leaving
        // `cordis.patch.yml`'s existing mode untouched when IPC is disabled.
        try ConfigFileUtils.withExclusiveConfig(path: rawPatchPath) { current in
            let prepared = DshPatchDocument.stripStandaloneEmptyArrayPlaceholder(in: current)
            return try markerEditor.upsertBlock(body: patchBody, in: prepared)
        }

        return resolvedPluginPath
    }

    static func remove(configDirectory: String? = nil) throws {
        let dir = configDirectory ?? defaultConfigDirectory
        let rawPatchPath = (dir as NSString).appendingPathComponent("cordis.patch.yml")
        let rawPluginPath = (dir as NSString).appendingPathComponent(fileName)

        // Remove the patch reference before deleting the `.mjs` module so
        // a concurrent DSH reload never encounters a dangling import.
        try ConfigFileUtils.withExclusiveConfig(path: rawPatchPath) { current in
            let removed = try markerEditor.removeBlock(in: current)
            return DshPatchDocument.restoreEmptyArrayPlaceholderIfNeeded(
                afterRemovingFrom: current,
                removed: removed
            )
        }

        try ConfigFileUtils.withExclusiveConfig(path: rawPluginPath) { _ in nil }
    }

    static func isInstalled(configDirectory: String? = nil) -> Bool {
        let dir = configDirectory ?? defaultConfigDirectory
        let rawPatchPath = (dir as NSString).appendingPathComponent("cordis.patch.yml")
        let rawPluginPath = (dir as NSString).appendingPathComponent(fileName)

        let patchContainsBlock: Bool
        if let resolvedPatch = try? ConfigFileUtils.resolveConfigPath(rawPatchPath),
           let patchData = try? Data(contentsOf: URL(fileURLWithPath: resolvedPatch)) {
            patchContainsBlock = markerEditor.containsBlock(in: patchData)
        } else {
            patchContainsBlock = false
        }
        if patchContainsBlock { return true }

        guard let resolvedPlugin = try? ConfigFileUtils.resolveConfigPath(rawPluginPath) else {
            return false
        }
        return FileManager.default.fileExists(atPath: resolvedPlugin)
    }

    // MARK: - Private

    private static var defaultConfigDirectory: String {
        AgentToolPaths.dshConfigDirectory
    }

    private static func managedBlockBody(pluginPathScalar: String) -> String {
        """
        - insert:
            - id: \(pluginEntryID)
              name: \(pluginPathScalar)
        """
    }

    private static func isOwnBodyLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return true }
        let ownPrefixes = [
            "- insert:",
            "- id: \(pluginEntryID)",
            "name:",
        ]
        return ownPrefixes.contains { trimmed.hasPrefix($0) && (trimmed != "name:" ? true : false) }
            || (trimmed.hasPrefix("name:") && trimmed.contains(fileName))
    }
}

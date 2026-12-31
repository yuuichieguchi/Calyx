// OmpExtensionManager.swift
// Calyx
//
// Manages `~/.omp/agent/extensions/calyx.ts`, the TypeScript extension
// Oh My Pi (`omp`) auto-loads from its user extensions directory.
//
// Unlike `pi` (`PiExtensionManager`), `omp` supports native Streamable
// HTTP MCP servers via `~/.omp/agent/mcp.json` (`OmpConfigManager`), so
// this extension registers no wrapper tools. It handles two concerns:
//   1. Main-session and subagent lifecycle events (`ctx.agent`) posted
//      to `/agent-event` (`X-Calyx-Agent-Kind: omp`).
//   2. Tool approvals across both non-`yolo` modes (relaying
//      `tool_approval_requested` and answering via
//      `ctx.resolveToolApproval`) and `yolo` mode (gating `tool_call`
//      through Calyx's Approval Inbox while pausing `omp`'s 30s handler
//      timer via `ctx.ui.confirm` when interactive UI is present).

import Foundation

enum OmpExtensionManager: Sendable {

    // MARK: - Constants

    static let fileName = "calyx.ts"

    static let scriptBody: String = """
    // calyx.ts
    // Installed by Calyx (OmpExtensionManager). Do not edit by hand:
    // reinstalling Calyx's AI Agent IPC support overwrites this file.
    //
    // Native MCP tools (`calyx-ipc` and `calyx-mcp`) are configured in
    // `~/.omp/agent/mcp.json`. This extension reports main-agent and
    // subagent lifecycle state to Calyx's Agents sidebar and bridges tool
    // approvals to Calyx's Approval Inbox.

    import { spawnSync } from "node:child_process";
    import { readFile, stat } from "node:fs/promises";

    export default function (pi: any) {
      const calyxPaneID = process.env.CALYX_SESSION_ID || process.env.CALYX_SURFACE_ID;
      const herdrPaneID = process.env.HERDR_PANE_ID;
      if (!calyxPaneID || herdrPaneID) {
        return;
      }

      const endpointPath =
        process.env.CALYX_ENDPOINT_FILE ?? \(AgentEndpointFile.javascriptFallbackPathExpression);
      let cachedEndpoint: any = null;
      let cachedEndpointMtimeMs: number | null = null;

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

      function calyxHeaders(endpoint: any) {
        return {
          "Authorization": `Bearer ${endpoint.token}`,
          "X-Calyx-Surface-ID": calyxPaneID as string,
          "X-Calyx-Agent-Kind": "\(AgentEntry.ompKind)",
          "Content-Type": "application/json",
        };
      }

      function isSubagent(ctx: any): boolean {
        return Boolean(
          ctx?.agent &&
          ctx.agent.kind === "sub" &&
          typeof ctx.agent.id === "string" &&
          ctx.agent.id.length > 0
        );
      }

      function sessionID(ctx: any): string | undefined {
        return ctx?.sessionManager?.getSessionId?.();
      }

      function buildPayload(hookEventName: string, ctx: any, extra: Record<string, unknown> = {}) {
        if (isSubagent(ctx)) {
          return {
            hook_event_name: hookEventName,
            agent_id: ctx.agent.id,
            agent_type: typeof ctx.agent.name === "string" && ctx.agent.name.length > 0
              ? ctx.agent.name
              : "subagent",
            cwd: ctx?.cwd,
            ...extra,
          };
        }
        return {
          hook_event_name: hookEventName,
          session_id: sessionID(ctx),
          cwd: ctx?.cwd,
          ...extra,
        };
      }

      async function postEvent(hookEventName: string, ctx: any, extra: Record<string, unknown> = {}) {
        try {
          const endpoint = await loadEndpoint();
          if (!liveEndpoint(endpoint)) {
            return;
          }
          await fetch(`http://127.0.0.1:${endpoint.port}/agent-event`, {
            method: "POST",
            headers: calyxHeaders(endpoint),
            body: JSON.stringify(buildPayload(hookEventName, ctx, extra)),
            signal: AbortSignal.timeout(2000),
          });
        } catch {
          // Never let a failed state ping disturb omp.
        }
      }

      // Tracks toolCallIds already handled during `yolo` mode's `tool_call`
      // gate: `"approved"` resolves a subsequent `tool_approval_requested`
      // immediately, and `"consulted"` (Calyx had approvals disabled or was
      // unreachable) skips posting a duplicate `/approval-request` while
      // leaving `omp`'s own TUI prompt in charge.
      const yoloHandledCallIds = new Map<string, "approved" | "consulted">();
      function rememberYoloCall(toolCallId: unknown, state: "approved" | "consulted") {
        if (typeof toolCallId !== "string" || !toolCallId) return;
        if (yoloHandledCallIds.size >= 256 && !yoloHandledCallIds.has(toolCallId)) {
          const oldest = yoloHandledCallIds.keys().next().value;
          if (oldest !== undefined) yoloHandledCallIds.delete(oldest);
        }
        yoloHandledCallIds.set(toolCallId, state);
      }

      pi.on("session_start", async (_event: any, ctx: any) => {
        await postEvent(isSubagent(ctx) ? "SubagentStart" : "SessionStart", ctx);
      });

      pi.on("session_switch", async (_event: any, ctx: any) => {
        yoloHandledCallIds.clear();
        if (!isSubagent(ctx)) {
          await postEvent("SessionStart", ctx);
        }
      });

      pi.on("before_agent_start", async (event: any, ctx: any) => {
        if (isSubagent(ctx)) return;
        if (event?.reason && event.reason !== "prompt") return;
        await postEvent("UserPromptSubmit", ctx);
      });

      pi.on("tool_execution_start", async (event: any, ctx: any) => {
        if (typeof event?.toolCallId === "string") {
          yoloHandledCallIds.delete(event.toolCallId);
        }
        await postEvent("PreToolUse", ctx, {
          tool_name: event?.toolName,
          tool_input: event?.args,
        });
      });

      pi.on("tool_execution_end", async (event: any, ctx: any) => {
        if (typeof event?.toolCallId === "string") {
          yoloHandledCallIds.delete(event.toolCallId);
        }
        await postEvent(event?.isError ? "PostToolUseFailure" : "PostToolUse", ctx, {
          tool_name: event?.toolName,
          tool_input: event?.args,
        });
      });

      pi.on("agent_end", async (event: any, ctx: any) => {
        if (event?.willContinue || event?.awaitingAsyncWork) return;
        yoloHandledCallIds.clear();
        await postEvent(isSubagent(ctx) ? "SubagentStop" : "Stop", ctx);
      });

      pi.on("session_shutdown", async (event: any, ctx: any) => {
        if (event?.reason === "reload") return;
        yoloHandledCallIds.clear();
        await postEvent(isSubagent(ctx) ? "SubagentStop" : "SessionEnd", ctx);
      });

      // Non-yolo approval relay: `omp` awaits `tool_approval_requested`
      // handlers before opening its own TUI prompt, so the long-poll
      // runs asynchronously and settles through `ctx.resolveToolApproval`.
      // Whichever UI answers first wins; answering in `omp` aborts
      // `event.signal`, dropping the HTTP connection so Calyx withdraws
      // its banner immediately.
      pi.on("tool_approval_requested", (event: any, ctx: any) => {
        void postEvent("\(ApprovalHookEvent.name)", ctx, {
          tool_name: event?.toolName,
          tool_input: event?.input,
        });

        if (!event?.answerable || typeof ctx?.resolveToolApproval !== "function") {
          return;
        }
        if (typeof event.toolCallId === "string" && yoloHandledCallIds.has(event.toolCallId)) {
          const prior = yoloHandledCallIds.get(event.toolCallId);
          yoloHandledCallIds.delete(event.toolCallId);
          if (prior === "approved") {
            try {
              ctx.resolveToolApproval(event.approvalId, "once");
            } catch {}
          }
          return;
        }

        void (async () => {
          let answer: any;
          try {
            const endpoint = await loadEndpoint();
            if (!liveEndpoint(endpoint)) {
              return;
            }
            const timeoutSignal = AbortSignal.timeout(\(ApprovalHookTiming.curlTimeoutSeconds * 1000));
            const signal = event.signal
              ? AbortSignal.any([event.signal, timeoutSignal])
              : timeoutSignal;
            const response = await fetch(`http://127.0.0.1:${endpoint.port}/approval-request`, {
              method: "POST",
              headers: calyxHeaders(endpoint),
              body: JSON.stringify({
                hook_event_name: "\(ApprovalHookEvent.name)",
                session_id: sessionID(ctx),
                cwd: ctx?.cwd,
                tool_name: event.toolName,
                tool_input: event.input,
              }),
              signal,
            });
            const text = await response.text();
            answer = text ? JSON.parse(text) : null;
          } catch {
            return;
          }
          if (event.signal?.aborted || !answer) return;
          try {
            if (answer.decision === "allow") {
              ctx.resolveToolApproval(event.approvalId, "once");
            } else if (answer.decision === "deny") {
              ctx.resolveToolApproval(
                event.approvalId,
                "deny",
                answer.reason ? { reason: answer.reason } : undefined
              );
            }
          } catch {}
        })();
      });

      pi.on("tool_approval_resolved", async (event: any, ctx: any) => {
        const denied = event?.outcome?.answer === "deny";
        await postEvent(denied ? "PostToolUseFailure" : "PreToolUse", ctx, {
          tool_name: event?.toolName,
        });
      });

      // Default `yolo` mode gate: `omp` skips `tool_approval_requested`
      // for ordinary tool calls in `yolo` mode, so `tool_call` gates them
      // through Calyx's Approval Inbox. When interactive UI is attached,
      // racing `/approval-request` against `ctx.ui.confirm` pauses `omp`'s
      // 30s active-handler timer (`createHandlerUIContext` pauses
      // `timeoutBudget` while a UI dialog is open) and lets either UI
      // answer first while cancelling the other.
      pi.on("tool_call", async (event: any, ctx: any) => {
        const mode = typeof ctx?.getApprovalMode === "function" ? ctx.getApprovalMode() : "yolo";
        if (mode !== "yolo") {
          return;
        }

        let endpoint: any;
        try {
          endpoint = await loadEndpoint();
          if (!liveEndpoint(endpoint)) {
            return;
          }
        } catch {
          return;
        }

        const requestBody = JSON.stringify({
          hook_event_name: "\(ApprovalHookEvent.name)",
          session_id: sessionID(ctx),
          cwd: ctx?.cwd,
          tool_name: event?.toolName,
          tool_input: event?.input,
        });

        if (ctx?.hasUI && typeof ctx?.ui?.confirm === "function") {
          const fetchAbort = new AbortController();
          const uiAbort = new AbortController();
          const timeoutSignal = AbortSignal.timeout(\(ApprovalHookTiming.curlTimeoutSeconds * 1000));
          const fetchSignal = AbortSignal.any([fetchAbort.signal, timeoutSignal]);

          void postEvent("\(ApprovalHookEvent.name)", ctx, {
            tool_name: event?.toolName,
            tool_input: event?.input,
          });

          const calyxPromise = (async () => {
            try {
              const response = await fetch(`http://127.0.0.1:${endpoint.port}/approval-request`, {
                method: "POST",
                headers: calyxHeaders(endpoint),
                body: requestBody,
                signal: fetchSignal,
              });
              const text = await response.text();
              const parsed = text ? JSON.parse(text) : null;
              return { source: "calyx" as const, answer: parsed, failed: false };
            } catch {
              return { source: "calyx" as const, answer: null, failed: true };
            }
          })();

          const summary = (() => {
            const input = event?.input;
            if (input && typeof input === "object") {
              if (typeof input.command === "string") return input.command.slice(0, 200);
              if (typeof input.path === "string") return input.path;
              if (typeof input.file_path === "string") return input.file_path;
            }
            return String(event?.toolName ?? "tool");
          })();

          const uiPromise = (async () => {
            try {
              const approved = await ctx.ui.confirm(
                `Approve ${String(event?.toolName ?? "tool")}?`,
                summary,
                { signal: uiAbort.signal }
              );
              return { source: "ui" as const, approved };
            } catch {
              return { source: "ui" as const, approved: undefined };
            }
          })();

          const winner = await Promise.race([calyxPromise, uiPromise]);
          if (winner.source === "calyx") {
            uiAbort.abort();
            await uiPromise.catch(() => {});
            if (winner.failed || !winner.answer) {
              rememberYoloCall(event?.toolCallId, "consulted");
              return;
            }
            if (winner.answer.decision === "deny") {
              await postEvent("PostToolUseFailure", ctx, { tool_name: event?.toolName });
              return { block: true, reason: winner.answer.reason };
            }
            rememberYoloCall(event?.toolCallId, "approved");
            await postEvent("PreToolUse", ctx, {
              tool_name: event?.toolName,
              tool_input: event?.input,
            });
            return;
          }

          fetchAbort.abort();
          await calyxPromise.catch(() => {});
          if (winner.approved === false) {
            await postEvent("PostToolUseFailure", ctx, { tool_name: event?.toolName });
            return { block: true, reason: "Tool call denied by user" };
          }
          rememberYoloCall(event?.toolCallId, "approved");
          await postEvent("PreToolUse", ctx, {
            tool_name: event?.toolName,
            tool_input: event?.input,
          });
          return;
        }

        // Headless fallback (`!ctx.hasUI`): stay within omp's 30s
        // non-dialog tool_call handler budget so a pending approval never
        // trips `#runToolCallHandler`'s timeout error.
        let answer: any;
        try {
          const response = await fetch(`http://127.0.0.1:${endpoint.port}/approval-request`, {
            method: "POST",
            headers: calyxHeaders(endpoint),
            body: requestBody,
            signal: AbortSignal.timeout(25_000),
          });
          const text = await response.text();
          answer = text ? JSON.parse(text) : null;
        } catch {
          rememberYoloCall(event?.toolCallId, "consulted");
          return;
        }
        if (!answer) {
          rememberYoloCall(event?.toolCallId, "consulted");
          return;
        }
        if (answer.decision === "deny") {
          return { block: true, reason: answer.reason };
        }
        rememberYoloCall(event?.toolCallId, "approved");
      });
    }
    """

    // MARK: - Public API

    static func install(extensionsDirectory: String? = nil) throws -> String {
        let scriptPath = extensionPath(extensionsDirectory: extensionsDirectory)
        let extensionsDir = (scriptPath as NSString).deletingLastPathComponent

        let fm = FileManager.default
        if !fm.fileExists(atPath: extensionsDir) {
            try fm.createDirectory(atPath: extensionsDir, withIntermediateDirectories: true)
        }

        let data = Data(scriptBody.utf8)
        try ConfigFileUtils.withExclusiveConfig(path: scriptPath, mode: 0o600, restoreModeOnNoWrite: true) { _ in data }
        return scriptPath
    }

    static func remove(extensionsDirectory: String? = nil) throws {
        let path = extensionPath(extensionsDirectory: extensionsDirectory)
        try ConfigFileUtils.withExclusiveConfig(path: path) { _ in nil }
    }

    static func isInstalled(extensionsDirectory: String? = nil) -> Bool {
        guard let resolved = try? ConfigFileUtils.resolveConfigPath(extensionPath(extensionsDirectory: extensionsDirectory)) else {
            return false
        }
        return FileManager.default.fileExists(atPath: resolved)
    }

    // MARK: - Private

    private static func extensionPath(extensionsDirectory: String?) -> String {
        let root = extensionsDirectory ?? defaultConfigDirectory
        let extensionsDir = (root as NSString).appendingPathComponent("extensions")
        return (extensionsDir as NSString).appendingPathComponent(fileName)
    }

    private static var defaultConfigDirectory: String {
        AgentToolPaths.ompConfigDirectory
    }
}

// MCPHeadersHelperScript.swift
// Calyx
//
// `calyx-mcp-headers`: the headers helper Claude Code (`headersHelper`)
// and Codex (`http_headers_helper`) run to obtain the IPC bearer header,
// so a renewed token reaches them without a config rewrite or a restart
// (spec Feature C, J6 / C-D3 / C-D17).

import Foundation

enum MCPHeadersHelperScript {

    static let fileName = "calyx-mcp-headers"

    /// Prints `{"Authorization":"Bearer <token>"}` and exits 0 when
    /// agent-endpoint.json passes `AgentEndpointFile.shellResolution`
    /// (readable, port/token, writer alive). On failure it prints `{}` and
    /// exits 0, except for kind `momonga`, which prints nothing and exits 1.
    /// Stderr is always empty.
    static let scriptBody: String = """
    #!/bin/sh
    # calyx-mcp-headers: run by Claude Code (`headersHelper` in
    # ~/.claude.json), Codex (`http_headers_helper` in
    # ~/.codex/config.toml) and MomongaCode (`headersHelper` in
    # ~/.momonga/mcp/calyx.json, second argument `momonga`) to obtain the
    # Calyx IPC Authorization header.
    #
    # shellResolution ends every failure with a bare `exit 0` and no
    # stdout; the EXIT trap decides how a failure ends.
    # - Claude Code and Codex: the trap prints `{}`. The client then sends
    #   the request without Authorization (V3-2), the server answers 401,
    #   and the user sees an auth error rather than a broken config.
    # - MomongaCode: the trap prints nothing and exits 1. MomongaCode then
    #   sends no request at all, so a process that took the port gets
    #   neither the initialize request nor the OAuth discovery that `{}`
    #   would lead to. The kind is read before the trap is set, so a signal
    #   in between cannot make momonga print `{}`.
    #
    # No surface guard: Claude Code outside Calyx (e.g. Terminal.app)
    # also uses calyx-ipc, so the header is printed whenever the endpoint
    # file's writer is alive.
    #
    # The token is 64 lowercase hex characters, so the JSON needs no
    # escaping. It is printed with the builtin printf, so it never enters
    # any child process's argv or environment.
    #
    # Edge cases: (a) if stdout is closed, the token printf fails, but
    # `emitted=1` still runs (no `set -e`), so nothing else is printed and
    # the script exits 0. (b) A signal arriving between the token printf
    # and `emitted=1` makes the EXIT trap append `{}`; the output
    # `{"Authorization":...}{}` is invalid JSON, so (V3-2) Claude Code
    # sends no Authorization and the server answers 401: the window fails
    # closed. For momonga the trap exits 1 instead, and MomongaCode does
    # not use the output of a helper that exits non-zero.
    #
    # Port binding (spec note 17): the config passes the port it was
    # written for as the first argument. A session started before a token
    # rotation keeps the old URL; without this check the helper would hand
    # the new token to whatever process now holds the old port. The
    # argument is captured before shellResolution, whose `set --` replaces
    # the positional parameters. A missing or empty argument fails closed.
    exec 2>/dev/null
    emitted=0
    helper_kind="$2"
    trap 'if [ "$emitted" != 1 ]; then if [ "$helper_kind" = momonga ]; then exit 1; fi; printf "{}"; fi' EXIT
    expected_port="$1"
    if [ -z "$expected_port" ]; then
        exit 0
    fi
    \(AgentEndpointFile.shellResolution(kindVariable: "helper_kind"))
    if [ "$port" != "$expected_port" ]; then
        exit 0
    fi
    printf '{"Authorization":"Bearer %s"}' "$token"
    emitted=1
    exit 0

    """

    /// The command line Claude Code (`headersHelper`) and Codex
    /// (`http_headers_helper`) run, used verbatim by both: the path in
    /// double quotes (it contains a space, `Application Support`), one
    /// space, then the port the config points at, which the script
    /// compares with agent-endpoint.json's port before printing the token.
    static func helperCommand(path: String, port: Int) -> String {
        "\"\(path)\" \(port)"
    }

    /// Installs the script (0755) into `directory`, returning its path.
    static func install(toDirectory directory: String) throws -> String {
        try AgentHookScript.installScript(body: scriptBody, fileName: fileName, toDirectory: directory)
    }

    /// Removes the script from `directory`. Best-effort: an absent file
    /// or directory is the expected state after a previous removal.
    static func remove(fromDirectory directory: String) {
        let path = (directory as NSString).appendingPathComponent(fileName)
        try? FileManager.default.removeItem(atPath: path)
    }
}

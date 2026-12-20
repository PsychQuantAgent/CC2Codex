import Foundation
import Testing

@testable import BridgeCore

struct ManualAdapterTests {
    private let active = BridgeOptions(autoSync: true, manualAdapters: true)
    private let fakeHook = """
        {"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"printf OK"}]}]}}
        """

    @Test func turningOffWatchingDoesNotApplyPendingChangesOrDisableAdapters() throws {
        let f = Fixture()
        try f.add()
        try f.add("event@demo", files: ["hooks/hooks.json": fakeHook])
        _ = try f.engine.sync(options: active)
        let existing = f.fake.state
        f.fake.operations.removeAll()
        try f.add("new@demo")
        let report = try f.engine.sync(options: BridgeOptions(autoSync: false, manualAdapters: true))
        #expect(report.dashboard.pendingChanges == 1)
        #expect(!report.dashboard.options.autoSync)
        #expect(try f.engine.preferences().manualAdapters)
        #expect(f.fake.state == existing)
        #expect(f.fake.operations.isEmpty)
        #expect(try f.engine.sync().installed == 1)
    }

    @Test func adapterSettingsOptInAndRoundTrip() throws {
        let f = Fixture()
        try f.add()
        try f.add("event@demo", files: ["hooks/hooks.json": fakeHook])
        let first = try f.engine.sync()
        #expect(first.dashboard.verifiedCount == 1)
        #expect(first.dashboard.options == BridgeOptions())
        let next = try f.engine.sync(options: active)
        #expect(next.dashboard.verifiedCount == 2)
        #expect(next.dashboard.adapterCount == 1)
        #expect(try f.engine.preferences() == active)
        let manual = f.locations.catalog.appending(path: "plugins/event/skills/hook-sessionstart")
        #expect(
            try String(contentsOf: manual.appending(path: "agents/openai.yaml"), encoding: .utf8)
                .contains("allow_implicit_invocation: false"))
        #expect(try !String(contentsOf: manual.appending(path: "SKILL.md"), encoding: .utf8).contains("printf OK"))
        let off = try f.engine.sync(options: BridgeOptions(autoSync: true))
        #expect(off.dashboard.verifiedCount == 1)
        #expect(off.dashboard.options.autoSync)
        #expect(!manual.exists)
        #expect(throws: BridgeError.self) {
            try f.engine.invoke(id: "event@demo", entry: "hook-sessionstart", arguments: ["run"]) { _ in true }
        }
    }

    @Test func onlySourcesWithoutExistingSkillsAreAdapted() throws {
        let f = Fixture()
        try f.add(files: ["skills/hello/SKILL.md": "Hello", "hooks/hooks.json": fakeHook])
        let report = try f.engine.sync(options: active)
        #expect(report.dashboard.adapterCount == 0)
        #expect(report.dashboard.items.first?.source.entries.map(\.name) == ["hello"])
    }

    @Test func agentIsExplicitInstructionsOnly() throws {
        let f = Fixture()
        try f.add(files: [
            "agents/demo.md": "---\nmodel: example\ndescription: 翻譯示範\n---\nOnly read these instructions."
        ])
        let r = try f.engine.sync(options: active)
        let entry = try #require(r.dashboard.items.first?.source.entries.first)
        #expect(entry.kind == .agent)
        #expect(entry.manual)
        let body = try f.engine.render(id: "paper@examples", entry: entry.name)
        #expect(body.contains("Only read these instructions."))
        #expect(!body.contains("model: example"))
        #expect(throws: BridgeError.self) {
            try f.engine.invoke(id: "paper@examples", entry: entry.name, arguments: []) { _ in true }
        }
    }

    @Test func hooksAskEveryTimeAndCancellationDoesNotRunAnything() throws {
        let f = Fixture()
        let root = try f.add(files: ["hooks/hooks.json": fakeHook])
        let object: JSONObject = [
            "hooks": [
                "SessionStart": [
                    [
                        "hooks": [
                            [
                                "type": "command",
                                "command": "echo ran >> \"$CLAUDE_PLUGIN_ROOT/check\"; /bin/cat",
                            ]
                        ]
                    ]
                ]
            ]
        ]
        try writeObject(object, at: root.appending(path: "hooks/hooks.json"))
        let marker = root.appending(path: "check")
        _ = try f.engine.sync(options: active)
        let guide = try f.engine.render(id: "paper@examples", entry: "hook-sessionstart")
        #expect(!guide.contains("echo ran"))
        #expect(!marker.exists)
        var decisions = 0
        func run(_ consent: Bool) throws -> String {
            try f.engine.invoke(
                id: "paper@examples", entry: "hook-sessionstart", arguments: ["run"],
                input: Data("{\"hook_event_name\":\"Other\"}".utf8)
            ) { request in
                decisions += 1
                #expect(request.source == "paper@examples")
                #expect(request.action.contains("SessionStart"))
                return consent
            }
        }
        #expect(throws: BridgeError.self) { try run(false) }
        #expect(!marker.exists)
        let value = try run(true)
        #expect(value.contains("SessionStart"))
        #expect(throws: BridgeError.self) { try run(false) }
        #expect(decisions == 3)
        #expect(try String(contentsOf: marker, encoding: .utf8) == "ran\n")
        _ = try f.engine.sync(pausing: "paper@examples")
        #expect(throws: BridgeError.self) { try run(true) }
        #expect(decisions == 3)
    }

    @Test func mcpFixtureNeedsConsentForEachListAndCall() throws {
        let f = Fixture()
        let server = """
            import json,sys,pathlib
            pathlib.Path(__file__).with_suffix('.started').touch()
            for line in sys.stdin:
                message=json.loads(line)
                if 'id' not in message: continue
                method=message['method']
                if method=='initialize': result={'protocolVersion':'2025-06-18'}
                elif method=='tools/list': result={'tools':[{'name':'demo'}]}
                else: result={'tool':message['params']['name'],'number':message['params']['arguments']['number']}
                print(json.dumps({'jsonrpc':'2.0','id':message['id'],'result':result}),flush=True)
            """
        let root = try f.add(files: ["demo.py": server, ".mcp.json": "{}"])
        try writeObject(
            [
                "mcpServers": [
                    "example": [
                        "command": "/usr/bin/python3", "args": ["-I", root.appending(path: "demo.py").path],
                    ]
                ]
            ], at: root.appending(path: ".mcp.json"))
        _ = try f.engine.sync(options: active)
        let started = root.appending(path: "demo.started")
        var approvals = 0
        func run(_ args: [String], _ allowed: Bool) throws -> String {
            try f.engine.invoke(
                id: "paper@examples", entry: "mcp", arguments: args,
                input: args.count == 2 ? Data("{\"number\":48}".utf8) : nil
            ) { _ in
                approvals += 1
                return allowed
            }
        }
        #expect(throws: BridgeError.self) { try run(["tools"], false) }
        #expect(!started.exists)
        let tools = try run(["tools"], true)
        #expect(tools.contains("demo"))
        #expect(started.exists)
        let detail = try run(["call", "demo"], true)
        #expect(detail.contains("48"))
        #expect(approvals == 3)
    }

    @Test func remoteConsentDoesNotLeakCredentialsAndDenialPreventsConnection() throws {
        let f = Fixture()
        try f.add(files: [
            ".mcp.json": """
            {"test":{"type":"http","url":"https://example.invalid/mcp","headers":{"Authorization":"sensitive-fixture"}}}
            """
        ])
        _ = try f.engine.sync(options: active)
        let text = try f.engine.render(id: "paper@examples", entry: "mcp")
        #expect(!text.contains("sensitive-fixture"))
        var calls = 0
        #expect(throws: BridgeError.self) {
            try f.engine.invoke(id: "paper@examples", entry: "mcp", arguments: ["tools"]) { action in
                calls += 1
                #expect(!action.detail.contains("sensitive-fixture"))
                #expect(action.detail.contains("example.invalid"))
                return false
            }
        }
        #expect(calls == 1)
    }

    @Test func moduleFallbackOnlyCalculatesProvidedNumbers() throws {
        let f = Fixture()
        for name in ["progress-bar", "token-weather"] {
            try f.add(name + "@example", files: ["hooks/hooks.json": "{\"modules\":[\"./do-not-load.tsx\"]}"])
        }
        let r = try f.engine.sync(options: active)
        #expect(r.dashboard.adapterCount == 2)
        var prompts = 0
        for row in r.dashboard.items {
            let entry = try #require(row.source.entries.first)
            let text = try f.engine.invoke(id: row.id, entry: entry.name, arguments: ["5", "20"]) { _ in
                prompts += 1
                return false
            }
            #expect(text.contains("25"))
            #expect(text.contains("5 / 20"))
        }
        #expect(prompts == 0)
    }

    @Test func lspOnlySendsTheSelectedDocumentToAFixture() throws {
        let f = Fixture()
        let server = """
            import json,sys
            file=sys.stdin.buffer
            opened=False
            while True:
                line=file.readline()
                if not line:break
                count=int(line.split(b':')[1]);file.readline()
                request=json.loads(file.read(count))
                if request['method']=='textDocument/didOpen':
                    opened=request['params']['textDocument']['text']=='let example = 42'
                if 'id' not in request:continue
                payload={'opened':opened} if request['method']=='textDocument/documentSymbol' else {}
                data=json.dumps({'jsonrpc':'2.0','id':request['id'],'result':payload}).encode()
                sys.stdout.buffer.write(b'Content-Length: '+str(len(data)).encode()+b'\\r\\n\\r\\n'+data)
                sys.stdout.flush()
            """
        let root = try f.add(files: ["server.py": server, "source.demo": "let example = 42"])
        try writeObject(
            [
                "fixture": [
                    "command": "/usr/bin/python3", "args": ["-I", root.appending(path: "server.py").path],
                    "extensionToLanguage": [".demo": "demo"],
                ]
            ], at: root.appending(path: ".lsp.json"))
        _ = try f.engine.sync(options: active)
        let text = try f.engine.invoke(
            id: "paper@examples", entry: "symbols", arguments: [root.appending(path: "source.demo").path]
        ) { _ in true }
        #expect(text.contains("true"))
    }
}

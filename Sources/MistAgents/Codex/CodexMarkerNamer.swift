import Foundation

enum CodexMarkerNamer {
    /// GPT Luna at effort none, in a one-shot app-server; nil on any failure. Never retries.
    static func name(text: String, context: String?, timeout: TimeInterval = 20) async -> String? {
        await run(input: CodexProtocol.markerInput(text: text, context: context),
                  instructions: CodexProtocol.markerInstructions, parse: { CodexProtocol.markerName(fromReply: $0) }, timeout: timeout)
    }

    static func title(text: String, timeout: TimeInterval = 20) async -> String? {
        await run(input: CodexProtocol.titleInput(String(text.prefix(6000))),
                  instructions: CodexProtocol.titleInstructions, parse: { CodexProtocol.titleName(fromReply: $0) }, timeout: timeout)
    }

    static func retitle(transcript: String, timeout: TimeInterval = 90) async -> String? {
        await run(input: CodexProtocol.retitleInput(transcript),
                  instructions: CodexProtocol.retitleInstructions, parse: { CodexProtocol.titleName(fromReply: $0) }, timeout: timeout)
    }

    private static func run(input: String, instructions: String, parse: @escaping @Sendable (String) -> String?, timeout: TimeInterval) async -> String? {
        guard timeout > 0, timeout.isFinite, !Task.isCancelled else { return nil }
        let (results, continuation) = AsyncStream<String?>.makeStream()
        // An unstructured race also bounds catalog loading, whose shared task need not honor cancellation.
        let work = Task {
            let name = await generate(input: input, instructions: instructions, parse: parse)
            continuation.yield(name)
            continuation.finish()
        }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            continuation.yield(nil)
            continuation.finish()
        }
        defer { work.cancel(); deadline.cancel() }
        var iterator = results.makeAsyncIterator()
        return await iterator.next() ?? nil
    }

    private static func generate(input: String, instructions: String, parse: @escaping @Sendable (String) -> String?) async -> String? {
        do {
            let snapshot = try await CodexModelCatalog.shared.load()
            guard !Task.isCancelled, snapshot.account == .chatgpt,
                  let luna = CodexProtocol.lunaModel(snapshot.models) else { return nil }
            let folder = FileManager.default.temporaryDirectory
            let process = try await CodexProcess.launch(folder: folder)
            defer { process.terminate() }
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await process.initialize()
                let result = try await process.request("thread/start", CodexProtocol.markerThreadStart(model: luna.id, cwd: folder,
                    instructions: instructions))
                guard let id = result["thread"]["id"].string, !id.isEmpty else { return nil }
                var thread = CodexMarkerThread(id: id, parse: parse)
                _ = try await process.request("turn/start", CodexProtocol.turnStart(threadId: id,
                    text: input, attachments: [], effort: "none", model: luna.id))
                for await output in process.output {
                    switch output {
                    case let .message(message):
                        if let outcome = thread.apply(message) {
                            if case let .named(name) = outcome { return name }
                            return nil
                        }
                    case .exited, .writeFailed: return nil
                    }
                }
                return nil
            } onCancel: {
                process.terminate()
            }
        } catch { return nil }
    }
}

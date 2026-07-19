import Foundation
import llama

/// Minimal llama.cpp runtime (Metal-accelerated) around the bundled xcframework.
/// Loads a GGUF model and streams generation token-by-token. All calls are
/// synchronous C — run them off the main thread. Used serially (one generation
/// at a time), hence `@unchecked Sendable`.
final class LlamaEngine: @unchecked Sendable {
    private let model: OpaquePointer
    private let ctx: OpaquePointer
    private let vocab: OpaquePointer
    private let sampler: UnsafeMutablePointer<llama_sampler>
    private static var backendReady = false

    init?(modelPath: String, contextTokens: UInt32 = 4096, seed: UInt32 = 0xDEAD_BEEF) {
        if !LlamaEngine.backendReady { llama_backend_init(); LlamaEngine.backendReady = true }

        var mparams = llama_model_default_params()
        #if targetEnvironment(simulator)
        mparams.n_gpu_layers = 0     // Metal compute is unreliable in the Simulator → run on CPU
        #else
        mparams.n_gpu_layers = 999   // offload all layers to Metal on device
        #endif
        guard let m = llama_model_load_from_file(modelPath, mparams) else { return nil }

        var cparams = llama_context_default_params()
        cparams.n_ctx = contextTokens
        cparams.n_batch = 512
        guard let c = llama_init_from_model(m, cparams) else { llama_model_free(m); return nil }

        guard let v = llama_model_get_vocab(m) else { llama_free(c); llama_model_free(m); return nil }

        let sparams = llama_sampler_chain_default_params()
        let s = llama_sampler_chain_init(sparams)!
        llama_sampler_chain_add(s, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(s, llama_sampler_init_top_p(0.95, 1))
        llama_sampler_chain_add(s, llama_sampler_init_temp(0.7))
        llama_sampler_chain_add(s, llama_sampler_init_dist(seed))

        model = m; ctx = c; vocab = v; sampler = s
    }

    deinit {
        llama_sampler_free(sampler)
        llama_free(ctx)
        llama_model_free(model)
    }

    /// Stream a completion for the fully-formatted prompt. `onToken` gets
    /// UTF-8-safe text chunks (multi-byte Cyrillic split across tokens is
    /// buffered until it decodes). Stops on end-of-generation, `maxTokens`,
    /// or when `isCancelled` returns true.
    func generate(prompt: String,
                  maxTokens: Int = 512,
                  isCancelled: () -> Bool = { false },
                  onToken: (String) -> Void) {
        llama_memory_clear(llama_get_memory(ctx), true)   // fresh KV cache each turn

        var promptTokens = tokenize(prompt, addSpecial: true)
        guard !promptTokens.isEmpty else { return }
        let decoded = promptTokens.withUnsafeMutableBufferPointer { bp -> Int32 in
            llama_decode(ctx, llama_batch_get_one(bp.baseAddress, Int32(bp.count)))
        }
        if decoded != 0 { return }

        var pending = [UInt8]()
        var generated = 0
        var cur = [llama_token](repeating: 0, count: 1)
        while generated < maxTokens && !isCancelled() {
            let tok = llama_sampler_sample(sampler, ctx, -1)
            if llama_vocab_is_eog(vocab, tok) { break }
            pending.append(contentsOf: pieceBytes(tok))
            if let s = String(bytes: pending, encoding: .utf8) {
                if !s.isEmpty { onToken(s) }
                pending.removeAll(keepingCapacity: true)
            }
            cur[0] = tok
            let rc = cur.withUnsafeMutableBufferPointer { bp -> Int32 in
                llama_decode(ctx, llama_batch_get_one(bp.baseAddress, 1))
            }
            if rc != 0 { break }
            generated += 1
        }
    }

    private func tokenize(_ text: String, addSpecial: Bool) -> [llama_token] {
        let byteLen = Int32(text.utf8.count)
        var buf = [llama_token](repeating: 0, count: Int(byteLen) + 16)
        let n = llama_tokenize(vocab, text, byteLen, &buf, Int32(buf.count), addSpecial, true)
        if n < 0 {
            buf = [llama_token](repeating: 0, count: Int(-n))
            _ = llama_tokenize(vocab, text, byteLen, &buf, Int32(buf.count), addSpecial, true)
            return buf
        }
        return Array(buf.prefix(Int(n)))
    }

    private func pieceBytes(_ token: llama_token) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 256)
        let n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, true)
        guard n > 0 else { return [] }
        return buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
    }
}

import Foundation
@preconcurrency import JavaScriptCore
import SonoraCore

/// Installs standard browser/Node runtime polyfills (timers, console, base64, TextEncoder/Decoder, URLSearchParams)
/// onto a JavaScriptCore context executed exclusively on `vmQueue`.
final class JSRuntimeEnvironment: @unchecked Sendable {
    private let vmQueue: DispatchQueue
    private weak var context: JSContext?
    private var timers: [Int: DispatchWorkItem] = [:]
    private var nextTimerId = 1
    var onLog: (@Sendable (PluginDiagnosticLog.Level, String) -> Void)?

    init(vmQueue: DispatchQueue) {
        self.vmQueue = vmQueue
    }

    func install(into context: JSContext) {
        self.context = context

        context.exceptionHandler = { [weak self] _, exception in
            let msg = exception?.toString() ?? "Unknown JS Exception"
            self?.onLog?(.error, msg)
        }

        // Globals alias
        context.evaluateScript("""
        if (typeof global === 'undefined') { globalThis.global = globalThis; }
        if (typeof window === 'undefined') { globalThis.window = globalThis; }
        globalThis.__sonoraTimerCbs = {};
        """)

        // Console
        let logFn: @convention(block) (String, JSValue) -> Void = { [weak self] levelStr, msgVal in
            let msg = msgVal.toString() ?? ""
            let level: PluginDiagnosticLog.Level
            switch levelStr {
            case "error": level = .error
            case "warn": level = .warning
            default: level = .info
            }
            self?.onLog?(level, msg)
        }
        context.setObject(unsafeBitCast(logFn, to: AnyObject.self), forKeyedSubscript: "__sonoraNativeLog" as NSString)

        // Timers
        let setTimeoutFn: @convention(block) (JSValue, JSValue) -> Int = { [weak self] cb, delayVal in
            guard let self, let ctx = self.context else { return 0 }
            let id = self.nextTimerId
            self.nextTimerId += 1
            ctx.objectForKeyedSubscript("__sonoraTimerCbs")?.setObject(cb, forKeyedSubscript: "\(id)" as NSString)
            let rawDelayMs = delayVal.isNumber ? delayVal.toDouble() : 0
            let clampedDelayMs: Int
            if rawDelayMs.isFinite && rawDelayMs > 0 {
                // Cap timer delay to 24 hours to prevent Int overflow traps from huge JS numbers (e.g. 1e30)
                clampedDelayMs = Int(min(rawDelayMs, 86_400_000.0))
            } else {
                clampedDelayMs = 0
            }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let ctx = self.context else { return }
                self.timers.removeValue(forKey: id)
                guard let store = ctx.objectForKeyedSubscript("__sonoraTimerCbs"),
                      let fn = store.objectForKeyedSubscript("\(id)"),
                      !fn.isUndefined else { return }
                store.deleteProperty("\(id)")
                fn.call(withArguments: [])
            }
            self.timers[id] = work
            self.vmQueue.asyncAfter(deadline: .now() + .milliseconds(clampedDelayMs), execute: work)
            return id
        }

        let clearTimeoutFn: @convention(block) (Int) -> Void = { [weak self] id in
            guard let self else { return }
            self.timers.removeValue(forKey: id)?.cancel()
            self.context?.objectForKeyedSubscript("__sonoraTimerCbs")?.deleteProperty("\(id)")
        }

        context.setObject(unsafeBitCast(setTimeoutFn, to: AnyObject.self), forKeyedSubscript: "setTimeout" as NSString)
        context.setObject(unsafeBitCast(clearTimeoutFn, to: AnyObject.self), forKeyedSubscript: "clearTimeout" as NSString)

        // Base64 helpers
        let atobFn: @convention(block) (String) -> String = { input in
            let data = Data(base64Encoded: input, options: .ignoreUnknownCharacters) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
        let btoaFn: @convention(block) (String) -> String = { input in
            Data(input.utf8).base64EncodedString()
        }
        context.setObject(unsafeBitCast(atobFn, to: AnyObject.self), forKeyedSubscript: "atob" as NSString)
        context.setObject(unsafeBitCast(btoaFn, to: AnyObject.self), forKeyedSubscript: "btoa" as NSString)

        // Pure JS polyfills: safe console formatter, TextEncoder/TextDecoder, URLSearchParams
        context.evaluateScript("""
        const __sonoraFormatArg = (a) => {
            if (a instanceof Error) return a.stack || (a.name + ': ' + a.message);
            if (a && typeof a === 'object') {
                try { return JSON.stringify(a); } catch (_) { return String(a); }
            }
            return String(a);
        };
        globalThis.console = {
            log: function(...args) { __sonoraNativeLog('info', args.map(__sonoraFormatArg).join(' ')); },
            info: function(...args) { __sonoraNativeLog('info', args.map(__sonoraFormatArg).join(' ')); },
            warn: function(...args) { __sonoraNativeLog('warn', args.map(__sonoraFormatArg).join(' ')); },
            error: function(...args) { __sonoraNativeLog('error', args.map(__sonoraFormatArg).join(' ')); }
        };

        globalThis.TextEncoder = class TextEncoder {
            encode(str = '') {
                const utf8 = unescape(encodeURIComponent(str));
                const arr = new Uint8Array(utf8.length);
                for (let i = 0; i < utf8.length; i++) arr[i] = utf8.charCodeAt(i);
                return arr;
            }
        };

        globalThis.TextDecoder = class TextDecoder {
            decode(arr) {
                if (!arr) return '';
                const bytes = arr instanceof ArrayBuffer ? new Uint8Array(arr) : new Uint8Array(arr.buffer, arr.byteOffset, arr.byteLength);
                let s = '';
                for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
                try { return decodeURIComponent(escape(s)); } catch (_) { return s; }
            }
        };

        globalThis.URLSearchParams = class URLSearchParams {
            constructor(init) {
                this._entries = [];
                if (typeof init === 'string') {
                    const clean = init.startsWith('?') ? init.slice(1) : init;
                    for (const part of clean.split('&')) {
                        if (!part) continue;
                        const idx = part.indexOf('=');
                        const k = idx >= 0 ? decodeURIComponent(part.slice(0, idx).replace(/\\+/g, ' ')) : decodeURIComponent(part);
                        const v = idx >= 0 ? decodeURIComponent(part.slice(idx + 1).replace(/\\+/g, ' ')) : '';
                        this._entries.push([k, v]);
                    }
                } else if (init && typeof init === 'object') {
                    for (const k of Object.keys(init)) this._entries.push([k, String(init[k])]);
                }
            }
            append(k, v) { this._entries.push([String(k), String(v)]); }
            set(k, v) { this._entries = this._entries.filter(([ek]) => ek !== String(k)); this._entries.push([String(k), String(v)]); }
            get(k) { const found = this._entries.find(([ek]) => ek === String(k)); return found ? found[1] : null; }
            toString() { return this._entries.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&'); }
        };
        """)
    }

    func invalidate() {
        vmQueue.async {
            for (_, item) in self.timers {
                item.cancel()
            }
            self.timers.removeAll()
        }
    }
}

import Foundation
@preconcurrency import JavaScriptCore

private final class JSBoundedSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct TaskState {
        var data = Data()
        var response: URLResponse?
        var exceededLimit = false
        let maxBytes: Int
        let completion: @Sendable (Data?, URLResponse?, Error?) -> Void
    }

    private let lock = NSLock()
    private var states: [Int: TaskState] = [:]

    func register(
        taskIdentifier: Int,
        maxBytes: Int,
        completion: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void
    ) {
        lock.withLock {
            states[taskIdentifier] = TaskState(maxBytes: maxBytes, completion: completion)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let scheme = request.url?.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let shouldCancel = lock.withLock { () -> Bool in
            guard var state = states[dataTask.taskIdentifier] else { return false }
            state.response = response
            if response.expectedContentLength > Int64(state.maxBytes) {
                state.exceededLimit = true
                states[dataTask.taskIdentifier] = state
                return true
            }
            states[dataTask.taskIdentifier] = state
            return false
        }
        completionHandler(shouldCancel ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let shouldCancel = lock.withLock { () -> Bool in
            guard var state = states[dataTask.taskIdentifier] else { return false }
            if state.data.count + data.count > state.maxBytes {
                state.exceededLimit = true
                state.data.removeAll(keepingCapacity: false)
                states[dataTask.taskIdentifier] = state
                return true
            }
            state.data.append(data)
            states[dataTask.taskIdentifier] = state
            return false
        }
        if shouldCancel {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished = lock.withLock { states.removeValue(forKey: task.taskIdentifier) }
        guard let finished else { return }
        if finished.exceededLimit {
            let limitErr = NSError(
                domain: "com.sonora.jsnetwork",
                code: -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Response body exceeded maximum allowed size (\(finished.maxBytes / (1024 * 1024)) MB)"
                ]
            )
            finished.completion(nil, finished.response, limitErr)
        } else {
            finished.completion(finished.data, finished.response, error)
        }
    }
}

final class JSNetworkBridge: @unchecked Sendable {
    static let maxResponseBytes = 32 * 1024 * 1024

    private let vmQueue: DispatchQueue
    private let session: URLSession
    private let sessionDelegate: JSBoundedSessionDelegate
    private weak var context: JSContext?
    private var inFlightTasks: [String: URLSessionDataTask] = [:]

    init(vmQueue: DispatchQueue) {
        self.vmQueue = vmQueue
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        let delegate = JSBoundedSessionDelegate()
        self.sessionDelegate = delegate
        self.session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func install(on targetObject: JSValue, in context: JSContext) {
        self.context = context
        context.evaluateScript("if (!globalThis.__sonoraCallbacks) { globalThis.__sonoraCallbacks = {}; }")

        let requestFn: @convention(block) (JSValue, JSValue, JSValue) -> JSValue = { [weak self] urlVal, optionsVal, callbackVal in
            guard let self, let ctx = self.context else {
                return JSValue(undefinedIn: context)
            }

            let urlString = urlVal.toString() ?? ""
            var options: JSValue? = (optionsVal.isObject && !optionsVal.isNull) ? optionsVal : nil
            let callback: JSValue

            let isOptionsFn = ctx.evaluateScript("(function(v){ return typeof v === 'function'; })")?
                .call(withArguments: [optionsVal])?.toBool() ?? false
            if isOptionsFn && callbackVal.isUndefined {
                callback = optionsVal
                options = nil
            } else {
                callback = callbackVal
            }

            guard let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                let err = JSValue(newErrorFromMessage: "Unsupported or invalid URL (only http/https allowed): \(urlString)", in: ctx)!
                callback.call(withArguments: [err])
                return JSValue(undefinedIn: ctx)
            }

            var req = URLRequest(url: url)
            let methodVal = options?.objectForKeyedSubscript("method")
            let method = (methodVal?.isUndefined == false && methodVal?.isNull == false)
                ? (methodVal!.toString() ?? "GET").uppercased()
                : "GET"
            req.httpMethod = method

            if let timeoutMs = options?.objectForKeyedSubscript("timeout"), timeoutMs.isNumber {
                req.timeoutInterval = max(1.0, timeoutMs.toDouble() / 1000.0)
            }

            if let headersVal = options?.objectForKeyedSubscript("headers"),
               headersVal.isObject,
               let dict = headersVal.toDictionary() {
                for (k, v) in dict {
                    if let key = k as? String {
                        req.setValue(String(describing: v), forHTTPHeaderField: key)
                    }
                }
            }

            if let formVal = options?.objectForKeyedSubscript("form"),
               formVal.isObject, !formVal.isNull,
               let dict = formVal.toDictionary() {
                var comps = URLComponents()
                comps.queryItems = dict.map { URLQueryItem(name: String(describing: $0.key), value: String(describing: $0.value)) }
                req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
                if req.value(forHTTPHeaderField: "Content-Type") == nil {
                    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                }
            } else if let bodyVal = options?.objectForKeyedSubscript("body"),
                      !bodyVal.isUndefined, !bodyVal.isNull {
                if bodyVal.isString {
                    req.httpBody = Data((bodyVal.toString() ?? "").utf8)
                } else if let bytes = JSBufferBridge.extractBytes(from: bodyVal, in: ctx) {
                    req.httpBody = Data(bytes)
                } else if bodyVal.isObject, let obj = bodyVal.toObject(),
                          JSONSerialization.isValidJSONObject(obj),
                          let jsonData = try? JSONSerialization.data(withJSONObject: obj) {
                    req.httpBody = jsonData
                    if req.value(forHTTPHeaderField: "Content-Type") == nil {
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                }
            }

            let taskId = UUID().uuidString
            if let store = ctx.objectForKeyedSubscript("__sonoraCallbacks") {
                store.setObject(callback, forKeyedSubscript: taskId as NSString)
            }

            let task = self.session.dataTask(with: req)
            self.sessionDelegate.register(
                taskIdentifier: task.taskIdentifier,
                maxBytes: Self.maxResponseBytes
            ) { [weak self] data, response, error in
                guard let self else { return }
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
                let statusMessage = HTTPURLResponse.localizedString(forStatusCode: statusCode)
                var mutableHeaders: [String: String] = [:]
                if let allHeaders = (response as? HTTPURLResponse)?.allHeaderFields {
                    for (k, v) in allHeaders {
                        mutableHeaders[String(describing: k).lowercased()] = String(describing: v)
                    }
                }
                let lowerHeaders = mutableHeaders
                let rawData = data ?? Data()
                let errorDesc = error?.localizedDescription

                self.vmQueue.async {
                    self.inFlightTasks.removeValue(forKey: taskId)
                    guard let ctx = self.context,
                          let store = ctx.objectForKeyedSubscript("__sonoraCallbacks"),
                          let cb = store.objectForKeyedSubscript(taskId),
                          !cb.isUndefined, !cb.isNull else {
                        return
                    }
                    store.deleteProperty(taskId)

                    if let errorDesc {
                        let jsErr = JSValue(newErrorFromMessage: errorDesc, in: ctx)!
                        cb.call(withArguments: [jsErr])
                        return
                    }

                    let bodyString = String(decoding: rawData, as: UTF8.self)
                    let contentType = lowerHeaders["content-type"]?.lowercased() ?? ""
                    let trimmed = bodyString.trimmingCharacters(in: .whitespacesAndNewlines)

                    let jsBody: Any
                    if (contentType.contains("json") || trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
                       let parsed = try? JSONSerialization.jsonObject(with: rawData, options: [.fragmentsAllowed]) {
                        jsBody = parsed
                    } else {
                        jsBody = bodyString
                    }

                    let respDict = JSValue(newObjectIn: ctx)!
                    respDict.setObject(statusCode, forKeyedSubscript: "statusCode" as NSString)
                    respDict.setObject(statusMessage, forKeyedSubscript: "statusMessage" as NSString)
                    respDict.setObject(lowerHeaders, forKeyedSubscript: "headers" as NSString)
                    respDict.setObject(jsBody, forKeyedSubscript: "body" as NSString)
                    respDict.setObject(bodyString, forKeyedSubscript: "raw" as NSString)
                    respDict.setObject(urlString, forKeyedSubscript: "url" as NSString)

                    cb.call(withArguments: [NSNull(), respDict, jsBody])
                }
            }

            self.inFlightTasks[taskId] = task
            task.resume()

            let cancelFn: @convention(block) () -> Void = { [weak self] in
                guard let self else { return }
                self.vmQueue.async {
                    self.inFlightTasks.removeValue(forKey: taskId)?.cancel()
                    self.context?.objectForKeyedSubscript("__sonoraCallbacks")?.deleteProperty(taskId)
                }
            }
            return JSValue(object: unsafeBitCast(cancelFn, to: AnyObject.self), in: ctx)
        }

        targetObject.setObject(unsafeBitCast(requestFn, to: AnyObject.self), forKeyedSubscript: "request" as NSString)
    }

    func cancelAll() {
        vmQueue.async {
            for (_, task) in self.inFlightTasks {
                task.cancel()
            }
            self.inFlightTasks.removeAll()
        }
    }
}

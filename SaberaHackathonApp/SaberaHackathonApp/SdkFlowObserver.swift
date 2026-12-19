import Foundation
import SaberaAppSDK

final class SdkFlowObserver: NSObject, Kotlinx_coroutines_coreFlowCollector, @unchecked Sendable {
    private let lock = NSLock()
    private var onValue: ((Any?) -> Void)?
    private var onError: ((Error) -> Void)?
    /// `true` (default): values are delivered on the main thread, and the flow waits until each one is handled.
    /// `false`: values are delivered synchronously on the SDK's collector thread (for high-rate streams such as
    /// mic audio that must not stall when the main thread is busy). `onValue` must then be thread-safe.
    private let deliverOnMain: Bool

    init(
        deliverOnMain: Bool = true,
        onValue: @escaping (Any?) -> Void,
        onError: @escaping (Error) -> Void = { _ in }
    ) {
        self.deliverOnMain = deliverOnMain
        self.onValue = onValue
        self.onError = onError
    }

    func collect(_ flow: Kotlinx_coroutines_coreFlow) {
        flow.collect(collector: self) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async {
                self?.currentOnError()?(error)
            }
        }
    }

    func cancel() {
        lock.withLock {
            onValue = nil
            onError = nil
        }
    }

    func emit(value: Any?, completionHandler: @escaping (Error?) -> Void) {
        guard deliverOnMain else {
            deliver(value, completionHandler: completionHandler)
            return
        }
        DispatchQueue.main.async { [self] in
            deliver(value, completionHandler: completionHandler)
        }
    }

    private func deliver(_ value: Any?, completionHandler: @escaping (Error?) -> Void) {
        guard let handler = lock.withLock({ onValue }) else {
            completionHandler(KotlinCancellationException().asError())
            return
        }
        handler(value)
        completionHandler(nil)
    }

    private func currentOnError() -> ((Error) -> Void)? {
        lock.withLock { onError }
    }
}

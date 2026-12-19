import Foundation
import os

/// Fixed-capacity, lock-protected ring buffer for real-time audio sample streaming.
/// Avoids heap allocations inside audio write paths once initialized.
final class RingBuffer<Element>: @unchecked Sendable {
    private var storage: [Element]
    private let capacity: Int
    private var writeIndex: Int = 0
    private var readIndex: Int = 0
    private var countValue: Int = 0
    private var lock = os_unfair_lock_s()

    init(capacity: Int, repeating defaultValue: Element) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        self.storage = Array(repeating: defaultValue, count: capacity)
    }

    var availableToRead: Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return countValue
    }

    func reset() {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        writeIndex = 0
        readIndex = 0
        countValue = 0
    }

    /// Writes samples into the ring buffer, dropping the oldest unread samples on overflow.
    func write(_ samples: UnsafeBufferPointer<Element>) {
        guard !samples.isEmpty else { return }
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        for sample in samples {
            storage[writeIndex] = sample
            writeIndex = (writeIndex + 1) % capacity
            if countValue == capacity {
                readIndex = (readIndex + 1) % capacity
            } else {
                countValue += 1
            }
        }
    }

    func write(_ samples: [Element]) {
        samples.withUnsafeBufferPointer { buffer in
            write(buffer)
        }
    }

    /// Pops exactly `requestedCount` samples into `destination` if available; returns false otherwise.
    @discardableResult
    func popExact(_ requestedCount: Int, into destination: inout [Element]) -> Bool {
        guard requestedCount > 0 else { return false }
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        guard countValue >= requestedCount else { return false }
        if destination.count < requestedCount {
            destination.reserveCapacity(requestedCount)
        }

        destination.removeAll(keepingCapacity: true)
        for _ in 0..<requestedCount {
            destination.append(storage[readIndex])
            readIndex = (readIndex + 1) % capacity
        }
        countValue -= requestedCount
        return true
    }

    /// Drains all currently buffered samples into `destination`.
    @discardableResult
    func drain(into destination: inout [Element]) -> Int {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        destination.removeAll(keepingCapacity: true)
        let n = countValue
        guard n > 0 else { return 0 }

        for _ in 0..<n {
            destination.append(storage[readIndex])
            readIndex = (readIndex + 1) % capacity
        }
        countValue = 0
        return n
    }
}

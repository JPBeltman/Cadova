import Foundation

extension Sequence {
    func paired() -> some Sequence<(Element, Element)> {
        zip(self, dropFirst())
    }

    func wrappedPairs() -> [(Element, Element)] {
        .init(zip(self, dropFirst() + Array(prefix(1))))
    }

    func reduce(_ function: (Element, Element) -> Element) -> Element? {
        reduce(nil as Element?) { output, input in
            output.map { function($0, input) } ?? input
        }
    }
}

extension Sequence {
    func sum<Value: AdditiveArithmetic>(_ accessor: (Element) -> Value) -> Value {
        map(accessor).reduce(Value.zero, +)
    }
}

extension Sequence where Element: AdditiveArithmetic {
    func sum() -> Element {
        reduce(.zero, +)
    }
}

extension Collection where Element: Sendable {
    func wrappedTriplets() -> [(Element, Element, Element)] where Index == Int {
        let n = count
        return (0..<n).map { i in
            (self[i], self[(i + 1) % n], self[(i + 2) % n])
        }
    }
}

extension Sequence where Element: Sendable {
    /// Concurrently maps each element via `transform`, returning results in input order.
    ///
    /// - Parameters:
    ///   - maxConcurrency: Upper bound on tasks running simultaneously. Defaults to
    ///     `.max` (unlimited — the historical behavior). Pass a smaller value when
    ///     the per-element work is heavy and the sequence is long, to avoid
    ///     scheduling thrash. Must be at least 1.
    ///   - transform: Per-element async transform.
    func asyncMap<T: Sendable>(
        maxConcurrency: Int = .max,
        _ transform: @Sendable @escaping (Element) async throws -> T
    ) async rethrows -> [T] {
        precondition(maxConcurrency >= 1, "maxConcurrency must be at least 1")
        return try await withThrowingTaskGroup(of: (Int, T).self) { group in
            var iterator = self.enumerated().makeIterator()
            var added = 0

            // Prime the group with up to `maxConcurrency` tasks.
            while added < maxConcurrency, let (index, element) = iterator.next() {
                group.addTask {
                    let value = try await transform(element)
                    return (index, value)
                }
                added += 1
            }

            // Collect results, refilling one task per completion so the group
            // never exceeds `maxConcurrency` in flight.
            var results: [T?] = []
            while let (index, value) = try await group.next() {
                if index >= results.count {
                    results.append(contentsOf: repeatElement(T?.none, count: index - results.count + 1))
                }
                results[index] = value

                if let (nextIndex, nextElement) = iterator.next() {
                    group.addTask {
                        let value = try await transform(nextElement)
                        return (nextIndex, value)
                    }
                }
            }

            return results.map { $0! }
        }
    }

    /// Concurrently maps each element via `transform`, dropping `nil` results,
    /// preserving the input order of non-`nil` values.
    ///
    /// See ``asyncMap(maxConcurrency:_:)`` for `maxConcurrency` semantics.
    func asyncCompactMap<T: Sendable>(
        maxConcurrency: Int = .max,
        _ transform: @Sendable @escaping (Element) async throws -> T?
    ) async rethrows -> [T] {
        precondition(maxConcurrency >= 1, "maxConcurrency must be at least 1")
        return try await withThrowingTaskGroup(of: (Int, T?).self) { group in
            var iterator = self.enumerated().makeIterator()
            var added = 0

            while added < maxConcurrency, let (index, element) = iterator.next() {
                group.addTask {
                    let value = try await transform(element)
                    return (index, value)
                }
                added += 1
            }

            var results: [T?] = []
            while let (index, value) = try await group.next() {
                if index >= results.count {
                    results.append(contentsOf: repeatElement(T?.none, count: index - results.count + 1))
                }
                results[index] = value

                if let (nextIndex, nextElement) = iterator.next() {
                    group.addTask {
                        let value = try await transform(nextElement)
                        return (nextIndex, value)
                    }
                }
            }

            return results.compactMap { $0 }
        }
    }
}

extension Collection where Element: Comparable {
    var isSortedNondecreasing: Bool { zip(self, dropFirst()).allSatisfy(<=) }
}

extension BidirectionalCollection where Index == Int {
    func binarySearchInterpolate<V: Vector>(key: Double) -> V where Element == (Double, V) {
        precondition(!isEmpty, "Array must not be empty")

        guard key > self.first!.0 else { return self.first!.1 }
        guard key < self.last!.0 else { return self.last!.1 }

        // Binary search for the correct interval
        var low = 0
        var high = self.count - 1

        while low <= high {
            let mid = (low + high) / 2
            let midKey = self[mid].0

            if midKey < key {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let (k0, v0) = self[high]
        let (k1, v1) = self[low]
        guard k1 - k0 != 0 else { return v0 }
        return v0 + (v1 - v0) * (key - k0) / (k1 - k0)
    }

    func binarySearchInterpolate<Result: LinearInterpolation>(
        target: Double,
        key: (Element) -> Double,
        result: (Element) -> Result
    ) -> Result {
        precondition(!isEmpty, "Array must not be empty")

        guard target > key(self.first!) else { return result(self.first!) }
        guard target < key(self.last!) else { return result(self.last!) }

        // Binary search for the correct interval
        var low = 0
        var high = self.count - 1

        while low <= high {
            let mid = (low + high) / 2
            let midKey = key(self[mid])

            if midKey < target {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let k0 = key(self[high]), k1 = key(self[low])
        guard k1 - k0 != 0 else { return result(self[high]) }

        return Result.linearInterpolation(result(self[high]), result(self[low]), factor: (target - k0) / (k1 - k0))
    }

    func binarySearch<Key: FloatingPoint>(target: Key, key: (Element) -> Key) -> (Index, fraction: Key) {
        precondition(!isEmpty, "Array must not be empty")

        guard target > key(self.first!) else { return (0, 0) }
        guard target < key(self.last!) else { return (count - 1, 0) }

        // Binary search for the correct interval
        var low = 0
        var high = self.count - 1

        while low <= high {
            let mid = (low + high) / 2
            let midKey = key(self[mid])

            if midKey < target {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let k0 = key(self[high]), k1 = key(self[low])
        guard k1 - k0 != 0 else { return (high, 0) }
        return (high, (target - k0) / (k1 - k0))
    }
}

extension Collection where Index == Int {
    subscript(wrap index: Int) -> Element {
        let m = index % count
        return self[m >= 0 ? m : m + count]
    }
}

import Foundation
import os

/// Thread-safe O(1) Least-Recently-Used cache backed by a doubly-linked list and hash map.
public final class LRUCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private final class Node {
        let key: Key
        var value: Value
        var prev: Node?
        var next: Node?

        init(key: Key, value: Value) {
            self.key = key
            self.value = value
        }
    }

    private struct Storage: @unchecked Sendable {
        var map: [Key: Node] = [:]
        var head: Node?
        var tail: Node?
    }

    public let capacity: Int
    private let lock = OSAllocatedUnfairLock(initialState: Storage())

    public init(capacity: Int = 512) {
        self.capacity = max(1, capacity)
    }

    public var count: Int {
        lock.withLock { $0.map.count }
    }

    public func value(forKey key: Key) -> Value? {
        lock.withLock { storage in
            guard let node = storage.map[key] else { return nil }
            moveToHead(node, in: &storage)
            return node.value
        }
    }

    public func insert(_ value: Value, forKey key: Key) {
        lock.withLock { storage in
            if let existing = storage.map[key] {
                existing.value = value
                moveToHead(existing, in: &storage)
                return
            }

            let newNode = Node(key: key, value: value)
            storage.map[key] = newNode
            insertAtHead(newNode, in: &storage)

            if storage.map.count > capacity, let evicted = removeTail(in: &storage) {
                storage.map.removeValue(forKey: evicted.key)
            }
        }
    }

    public func removeAll() {
        lock.withLock { storage in
            storage.map.removeAll()
            storage.head = nil
            storage.tail = nil
        }
    }

    // MARK: - Doubly-Linked List Helpers

    private func moveToHead(_ node: Node, in storage: inout Storage) {
        guard storage.head !== node else { return }
        detach(node, in: &storage)
        insertAtHead(node, in: &storage)
    }

    private func insertAtHead(_ node: Node, in storage: inout Storage) {
        node.prev = nil
        node.next = storage.head
        storage.head?.prev = node
        storage.head = node
        if storage.tail == nil {
            storage.tail = node
        }
    }

    private func detach(_ node: Node, in storage: inout Storage) {
        let prev = node.prev
        let next = node.next
        if let prev {
            prev.next = next
        } else {
            storage.head = next
        }
        if let next {
            next.prev = prev
        } else {
            storage.tail = prev
        }
        node.prev = nil
        node.next = nil
    }

    private func removeTail(in storage: inout Storage) -> Node? {
        guard let tail = storage.tail else { return nil }
        detach(tail, in: &storage)
        return tail
    }
}

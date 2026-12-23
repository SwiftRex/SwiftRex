// SPDX-License-Identifier: Apache-2.0

#if os(Android)
    import SwiftRex
    @testable import SwiftRexAndroid
    import Testing

    /// What crosses to Kotlin, read here the way swift-java's objects read it: by address.
    @MainActor
    @Suite struct StoreHandleTests {
        private enum Action: Sendable { case add(Int), leave }

        private func store(_ initial: Int?) -> Store<Action, Int?, Void> {
            Store(
                initial: initial,
                behavior: Reducer.reduce { action, state in
                    switch action {
                    case let .add(amount): state = state.map { $0 + amount }
                    case .leave: state = nil
                    }
                }.asBehavior(),
                environment: ()
            )
        }

        private func send(_ action: Action, to handle: StoreHandle) {
            withUnsafePointer(to: action) { handle.dispatch(Int(bitPattern: $0)) }
        }

        /// Takes a state over, as the arena of a swift-java object does.
        private func take(_ address: Int) -> Int? {
            UnsafeMutablePointer<Int>(bitPattern: address).map { pointer in
                defer { pointer.deallocate() }
                return pointer.move()
            }
        }

        @Test func followsTheStateFromTheCurrentOne() {
            let handle = StoreHandle(leaving: store(1))
            var states: [Int?] = []
            let token = handle.observe { states.append(take($0)) }
            send(.add(2), to: handle)
            #expect(states == [1, 3])
            token.cancel()
            send(.add(2), to: handle)
            #expect(states == [1, 3])
        }

        @Test func equalStatesReachKotlinOnce() {
            let handle = StoreHandle(leaving: store(1))
            var states: [Int?] = []
            let token = handle.observe { states.append(take($0)) }
            send(.add(0), to: handle)
            #expect(states == [1])
            token.cancel()
        }

        @Test func aScreenThatLeavesKeepsItsLastState() {
            let handle = StoreHandle(leaving: store(1))
            var states: [Int?] = []
            let token = handle.observe { states.append(take($0)) }
            send(.leave, to: handle)
            #expect(states == [1])
            token.cancel()
        }
    }
#endif

import SwiftUI

/// View-local state, equivalent to `@State`. In the macOS 27 SDK `@State` is a macro whose
/// plugin ships only with Xcode; this keeps the app buildable with the Command Line Tools alone.
@MainActor @propertyWrapper
struct Local<Value>: @MainActor DynamicProperty {
    private final class Box: ObservableObject { @Published var value: Value; init(_ v: Value) { value = v } }
    @StateObject private var box: Box
    init(wrappedValue: Value) { _box = StateObject(wrappedValue: Box(wrappedValue)) }
    var wrappedValue: Value { get { box.value } nonmutating set { box.value = newValue } }
    var projectedValue: Binding<Value> { Binding(get: { box.value }, set: { box.value = $0 }) }
}
extension Local where Value: ExpressibleByNilLiteral { init() { self.init(wrappedValue: nil) } }

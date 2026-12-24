/// Nothing watches for changes in the cloud, so these only hold the value.
public protocol ObservableObject: AnyObject {}

@propertyWrapper
public struct Published<Value> {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public var projectedValue: AnyPublisher<Value, Never> { AnyPublisher() }
}

public struct AnyPublisher<Output, Failure: Error> {
    init() {}
    public func map<Result>(_ transform: @escaping (Output) -> Result) -> AnyPublisher<Result, Failure> { .init() }
    public func eraseToAnyPublisher() -> Self { self }
}

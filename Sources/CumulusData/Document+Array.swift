import MongoKitten

extension Document {
    /// A BSON array of `values`, in time that grows with their number.
    ///
    /// The driver's own ways to build one, `Document.append(_:)` and encoding
    /// a Swift array, count the elements already there before each new one,
    /// so twice the values take four times as long (BSON 8.2.2, #701). Here
    /// the position is known, and is written as the element's key.
    init(array values: [any Primitive]) {
        self.init(isArray: true)
        for (index, value) in values.enumerated() {
            appendValue(value, forKey: String(index))
        }
    }
}

import CumulusData

/// Who wrote a `Note`, stored inside the note's own document rather than in
/// a collection of its own. Rails analogue: Mongoid's `embeds_one`.
///
/// Hold an `@Embedded` value non-optionally, as `Note.author` does; its
/// fields are then queryable through the parent.
@Embedded
struct Author: Equatable {
    var name: String
    var handle: String?
}

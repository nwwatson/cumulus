// Compile-fail fixture for CompileFailTests (#362, ADR 0060): CumulusData
// re-exports the one name `ObjectId` (the same type as `ObjectID`) and
// nothing else of the driver, so `Document` is not in scope in a file that
// imports only CumulusData. The control (the file without the marked line)
// pins that `ObjectId` and `ObjectID` are one type. It must not import
// Foundation, Vapor, MongoKitten or BSON.
import CumulusData

func sameType(_ id: ObjectID) -> ObjectId { id }
func rawStage(_ stage: Document) {}  // COMPILE-FAIL

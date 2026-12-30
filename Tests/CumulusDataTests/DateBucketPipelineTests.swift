import Foundation
import MongoKitten
import Testing

@testable import CumulusData

// The pipelines `count(groupedBy:per:on:)` and both `countDistinct` send
// (#480, ADR 0076 §4 and §6), compared whole, in the documented key order.
// No MongoDB: `DateBucketIntegrationTests` covers behaviour.

@Model("date_bucket_pipeline_views")
private struct View {
    var id: ObjectID
    var postID: ObjectID
    var ipHash: String
    var createdAt: Date
    var confirmedAt: Date?
}

private func dateStages(_ path: String, unit: String) -> [Document] {
    [
        [
            "$group": [
                "_id": ["$dateTrunc": ["date": "$" + path, "unit": unit, "timezone": "UTC"] as Document]
                    as Document,
                "count": ["$sum": Int32(1)] as Document,
            ] as Document
        ],
        ["$match": ["_id": ["$ne": Null()] as Document] as Document],
        ["$sort": ["_id": Int32(1)] as Document],
    ]
}

@Suite("date-bucket and distinct-count pipelines")
struct DateBucketPipelineTests {
    @Test("per day: the where filter is the $match, then $dateTrunc in UTC, $ne null, $sort")
    func perDay() throws {
        let query = View.where(\.ipHash == "a")
        let pipeline = try query.dateBucketPipeline(for: \.createdAt, per: .day)
        #expect(pipeline[0] == ["$match": query.filter])
        #expect(
            pipeline
                == [["$match": ["ipHash": "a"] as Document]] + dateStages("createdAt", unit: "day"))
    }

    @Test("per month differs only in the unit")
    func perMonth() throws {
        let pipeline = try View.where(\.ipHash == "a").dateBucketPipeline(for: \.createdAt, per: .month)
        #expect(
            pipeline
                == [["$match": ["ipHash": "a"] as Document]] + dateStages("createdAt", unit: "month"))
    }

    @Test("an optional date emits the same shape with its own path; unfiltered matches everything")
    func optionalDateUnfiltered() throws {
        let pipeline = try Query<View>().dateBucketPipeline(for: \.confirmedAt, per: .day)
        #expect(pipeline[0] == ["$match": [:] as Document])
        #expect(pipeline == [["$match": [:] as Document]] + dateStages("confirmedAt", unit: "day"))
    }

    @Test("countDistinct is $match, $group by value, $ne null, $count")
    func distinct() throws {
        let query = View.where(\.ipHash == "a")
        let pipeline = try query.distinctCountPipeline(\.ipHash)
        #expect(pipeline[0] == ["$match": query.filter])
        #expect(
            pipeline == [
                ["$match": ["ipHash": "a"] as Document],
                ["$group": ["_id": "$ipHash"] as Document],
                ["$match": ["_id": ["$ne": Null()] as Document] as Document],
                ["$count": "count"],
            ])
    }

    @Test("grouped countDistinct is $match, $group by pair, $ne null on the value, $group with $sum")
    func distinctGrouped() throws {
        let pipeline = try Query<View>().distinctCountPipeline(\.ipHash, groupedBy: \.postID)
        // A missing group key is null, so it pairs as a stored null does (#753).
        let key: Document = ["$ifNull": ["$postID", Null()] as Document]
        #expect(
            pipeline == [
                ["$match": [:] as Document],
                ["$group": ["_id": ["k": key, "v": "$ipHash"] as Document] as Document],
                ["$match": ["_id.v": ["$ne": Null()] as Document] as Document],
                ["$group": ["_id": "$_id.k", "count": ["$sum": Int32(1)] as Document] as Document],
            ])
    }

    @Test("the stages MongoKitten builds match the documented ones")
    func driverStagesMatch() throws {
        let date = try Query<View>().dateBucketPipeline(for: \.createdAt, per: .day)
        #expect(Sort(by: "_id", direction: .ascending).stage == date.last)
        let distinct = try Query<View>().distinctCountPipeline(\.ipHash)
        #expect(Count(to: "count").stage == distinct.last)
    }
}

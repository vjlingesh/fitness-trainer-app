import XCTest

@testable import FitnessTrainer

/// The 3D body map's contract: every `body.yaml` group id is a node in `body.glb`, and every node
/// is a group id.
///
/// The Python suite asserts the same mapping at build time, against `mesh_map.yaml`. This is the
/// app-side half, and it is the one that catches the failure that actually reaches a phone: the
/// asset bundled in *this build* disagreeing with the catalog bundled in *this build*. A group
/// with no mesh is a region that can never light; a mesh with no group is a shape that never
/// fills and reads as fully recovered. Both were real bugs in the 2D map's lifetime.
final class BodyMeshContractTests: XCTestCase {
    func testTheModelIsBundled() throws {
        XCTAssertNotNil(Bundle.main.url(forResource: "body", withExtension: "glb"))
    }

    func testEveryGroupIdHasAMesh() throws {
        let names = try Self.meshNames()
        let groups = Set(try Self.groups().map(\.id))
        XCTAssertTrue(
            groups.isSubset(of: names),
            "body.yaml groups with no mesh: \(groups.subtracting(names).sorted())"
        )
    }

    func testEveryMeshMapsBackToAGroupId() throws {
        let names = try Self.meshNames()
        let groups = Set(try Self.groups().map(\.id))
        XCTAssertTrue(
            names.isSubset(of: groups),
            "meshes with no group: \(names.subtracting(groups).sorted())"
        )
    }

    /// Decision D1: the deep structures must actually be present, not quietly dropped. They are
    /// the ids FT-023 split out, and the reason the map can say whether the cuff work was done.
    func testTheDeepStructuresArePresent() throws {
        let names = try Self.meshNames()
        for id in BodyMeshPayload.deepGroupIds(groups: try Self.groups()) {
            XCTAssertTrue(names.contains(id), "\(id) has no mesh")
        }
    }

    // MARK: - Reading the glb

    /// Node names out of the glb's JSON chunk: a 12-byte header, then a length-prefixed chunk.
    /// The Python side walks the same bytes, so both halves agree on what "a node name" is.
    /// Context geometry — bone and filler muscle — is namespaced `ctx_` and deliberately has no
    /// group behind it. It fills the neck, hips, ankles and hands so the body is not full of holes.
    /// The join is asserted over the trainable nodes only.
    private static func meshNames() throws -> Set<String> {
        try allNodeNames().filter { !$0.hasPrefix("ctx_") }
    }

    func testContextGeometryIsPresent() throws {
        let context = try Self.allNodeNames().filter { $0.hasPrefix("ctx_") }
        XCTAssertFalse(context.isEmpty, "no context geometry: the model will have visible gaps")
    }

    private static func allNodeNames() throws -> Set<String> {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "body", withExtension: "glb"))
        let data = try Data(contentsOf: url)

        let length = data[12..<16].withUnsafeBytes { $0.load(as: UInt32.self) }
        let json = data[20..<(20 + Int(length))]
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: json) as? [String: Any]
        )
        let meshes = root["meshes"] as? [[String: Any]] ?? []
        return Set(meshes.compactMap { $0["name"] as? String })
    }

    private static func groups() throws -> [MuscleGroup] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "plan", withExtension: "json"))
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: url))
        return plan.body.groups
    }
}
